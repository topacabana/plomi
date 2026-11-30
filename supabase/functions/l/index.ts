// PLOMI — l : résolution des liens courts (table short_links).
// GET /functions/v1/l?c=<code>  → redirection 302 vers un lien signé de 10 minutes du fichier.
// verify_jwt = false : le lien est ouvert depuis un mail ou un PDF, sans session ; le code (10 caractères
// aléatoires, ~59 bits) et l'expiration (7 jours pour les archives, 30 jours pour les vidéos des rapports)
// font office de contrôle d'accès, comme le lien signé.
// v2 : message d'expiration sans durée fixe (les vidéos des rapports ont 30 jours).
// v3 : vidéo .mov de l'iPhone (type video/quicktime) : Chrome / Edge / Firefox la téléchargent au lieu de la lire.
//      À la première ouverture, le fichier est réenregistré au même endroit avec le type video/mp4 (mêmes octets,
//      conteneur compatible) : le navigateur l'ouvre alors dans son lecteur intégré.
// v4 : réenregistrement en octets bruts (le Blob téléchargé imposait son type video/quicktime).
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const page = (msg: string, status: number) =>
  new Response(
    `<!doctype html><meta charset="utf-8"><title>PLOMI</title><body style="font-family:system-ui;padding:40px;color:#1e3a8a"><h2>PLOMI</h2><p>${msg}</p></body>`,
    { status, headers: { "Content-Type": "text/html; charset=utf-8" } },
  );

Deno.serve(async (req) => {
  const code = new URL(req.url).searchParams.get("c") ?? "";
  if (!/^[A-Za-z0-9]{10}$/.test(code)) return page("Lien invalide.", 400);
  const { data: link } = await admin.from("short_links").select("bucket,path,file_name,expires_at").eq("code", code).maybeSingle();
  if (!link) return page("Lien introuvable.", 404);
  if (new Date(link.expires_at) < new Date()) return page("Ce lien a expiré. Demandez un nouvel envoi ou régénérez le rapport.", 410);
  if (!link.file_name && /\.(mov|qt)$/i.test(link.path)) {
    try {
      const dir = link.path.split("/").slice(0, -1).join("/"), name = link.path.split("/").pop()!;
      const { data: items } = await admin.storage.from(link.bucket).list(dir, { search: name, limit: 5 });
      const meta = items?.find((i) => i.name === name)?.metadata as { mimetype?: string } | undefined;
      if (meta?.mimetype !== "video/mp4") {
        const { data: blob } = await admin.storage.from(link.bucket).download(link.path);
        // octets bruts : avec un Blob, supabase-js garde le type d'origine (video/quicktime) et ignore contentType
        if (blob) await admin.storage.from(link.bucket).upload(link.path, new Uint8Array(await blob.arrayBuffer()), { contentType: "video/mp4", upsert: true });
      }
    } catch (_) { /* en cas d'échec, on sert le fichier tel quel */ }
  }
  const { data: signed, error } = await admin.storage.from(link.bucket)
    .createSignedUrl(link.path, 600, link.file_name ? { download: link.file_name } : undefined);
  if (error || !signed) return page("Fichier indisponible.", 404);
  return new Response(null, { status: 302, headers: { Location: signed.signedUrl, "Cache-Control": "no-store" } });
});
