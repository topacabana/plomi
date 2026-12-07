// PLOMI — beneficiary-mail
// Envoie les e-mails au bénéficiaire mis en file par la base (table beneficiary_email_outbox) :
//   welcome    : « Bienvenue chez PLOMI », à la diffusion du mandat
//   assigned   : un expert a pris en charge le dossier (nom, société, créneau retenu)
//   completion : lien « choisissez vos créneaux » (envoi groupé depuis un import, ou redrop sans créneaux)
//   redrop     : un second passage d'expert est nécessaire (rapport refusé, nouveau mandat -R)
//
// Appelée chaque minute par pg_cron avec { token } (jeton du coffre Vault, vérifié en base),
// seulement quand des e-mails attendent. Jusqu'à 100 e-mails par passage, 3 essais par e-mail.
// Les données sont relues au moment de l'envoi (créneau à jour, expert toujours attribué).
// Secrets : BREVO_API_KEY, facultatif BREVO_SENDER_EMAIL / BREVO_SENDER_NAME. verify_jwt = false.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const esc = (s: unknown) =>
  String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));

const frame = (title: string, body: string) => `<!doctype html><html lang="fr"><body style="margin:0;background:#f4f5f7;font-family:Arial,Helvetica,sans-serif;color:#1f2937">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="100%" style="max-width:520px;background:#ffffff;border:1px solid #e5e7eb;border-radius:12px" cellpadding="0" cellspacing="0">
<tr><td style="padding:24px 24px 8px"><div style="font-size:13px;color:#1e3a8a;font-weight:bold;letter-spacing:.5px">PLOMI</div>
<h1 style="font-size:20px;margin:8px 0 0;color:#1e3a8a">${title}</h1></td></tr>
<tr><td style="padding:8px 24px 24px;font-size:15px;line-height:1.5">${body}</td></tr></table>
<p style="font-size:12px;color:#6b7280;max-width:520px">Message automatique envoyé par PLOMI pour le compte de votre assureur. Merci de ne pas y répondre.</p>
</td></tr></table></body></html>`;

type Item = {
  id: string; kind: "welcome" | "assigned" | "completion" | "redrop"; token?: string; is_redrop?: boolean;
  email?: string; first_name?: string; last_name?: string; reference?: string; insurer_file_number?: string;
  organization?: string; insurer?: string; address?: string; slot_at?: string;
  expert_first_name?: string; expert_last_name?: string; expert_company?: string; still_assigned?: boolean;
};

const slotText = (iso?: string) => {
  if (!iso) return null;
  const d = new Date(iso);
  const day = d.toLocaleDateString("fr-FR", { weekday: "long", day: "numeric", month: "long", timeZone: "Europe/Paris" });
  const hour = d.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit", timeZone: "Europe/Paris" }).replace(":", "h");
  return `le ${day} à ${hour}`;
};

function build(it: Item, origin: string | null): { subject: string; html: string; text: string } | null {
  const hello = `Bonjour${it.first_name ? " " + it.first_name : ""},`;
  const ref = it.insurer_file_number ? `dossier ${it.insurer_file_number}` : `dossier ${it.reference ?? ""}`;
  const sign = it.organization ?? "L'équipe PLOMI";

  if (it.kind === "welcome") {
    const p = [
      "Bienvenue chez PLOMI.",
      "Votre assurance nous a communiqué votre demande d'expertise et nous avons pris en charge votre dossier.",
      "Un expert va prendre en charge votre dossier incessamment sous peu, nous vous tenons informé dès que c'est le cas !",
      "Pensez à vous munir de votre téléphone : l'intervention demande un contrôle de l'identité de l'expert, pour votre sécurité et celle de l'expert. Vous pouvez valider le code de l'expert par mail.",
    ];
    return {
      subject: `Votre ${ref} est pris en charge`,
      html: frame("Bienvenue chez PLOMI", `<p>${esc(hello)}</p>${p.slice(1).map((x) => `<p>${esc(x)}</p>`).join("")}<p>Cordialement,<br>${esc(sign)}</p>`),
      text: `${hello}\n\n${p.join("\n\n")}\n\nCordialement,\n${sign}`,
    };
  }

  if (it.kind === "redrop") {
    const p = [
      "Après examen du rapport de la première intervention, un second passage d'expert est nécessaire pour votre dossier.",
      "Nous revenons vers vous très rapidement : vous recevrez un e-mail dès qu'un expert aura pris en charge ce nouveau passage, avec la date et l'heure de son intervention.",
      "Comme pour la première visite, gardez votre téléphone à portée de main : un code vous permettra de vérifier l'identité de l'expert.",
    ];
    return {
      subject: `Votre ${ref} : un second passage d'expert est nécessaire`,
      html: frame("Un second passage d'expert est nécessaire", `<p>${esc(hello)}</p>${p.map((x) => `<p>${esc(x)}</p>`).join("")}<p>Cordialement,<br>${esc(sign)}</p>`),
      text: `${hello}\n\n${p.join("\n\n")}\n\nCordialement,\n${sign}`,
    };
  }

  if (it.kind === "assigned") {
    if (!it.still_assigned) return null;
    const who = [it.expert_first_name, it.expert_last_name].filter(Boolean).join(" ");
    const when = slotText(it.slot_at);
    const l1 = when ? `Un expert a pris en charge votre dossier, il va intervenir ${when}.`
                    : "Un expert a pris en charge votre dossier, il vous contactera pour convenir de la date d'intervention.";
    const info = [who && `Expert : ${who}`, it.expert_company && `Société : ${it.expert_company}`, it.address && `Adresse : ${it.address}`].filter(Boolean) as string[];
    const l2 = "Le jour de l'intervention, gardez votre téléphone à portée de main : vous recevrez un code pour vérifier l'identité de l'expert.";
    return {
      subject: `Votre ${ref} : un expert a été désigné`,
      html: frame("Un expert a pris en charge votre dossier", `<p>${esc(hello)}</p><p>${esc(l1)}</p>`
        + `<p style="background:#f1f5f9;border-radius:8px;padding:12px 14px">${info.map(esc).join("<br>")}</p>`
        + `<p>${esc(l2)}</p><p>Cordialement,<br>${esc(sign)}</p>`),
      text: `${hello}\n\n${l1}\n\n${info.join("\n")}\n\n${l2}\n\nCordialement,\n${sign}`,
    };
  }

  // completion
  if (!it.token || !origin) return null;
  const link = `${origin}/completer-dossier?t=${encodeURIComponent(it.token)}`;
  const by = it.insurer ? `${it.organization} pour le compte de ${it.insurer}` : String(it.organization ?? "Votre assureur");
  const intro = it.is_redrop
    ? `Après examen du rapport de la première intervention, un second passage d'expert est nécessaire pour votre sinistre (${ref}) au ${it.address}.`
    : `${by} a missionné un expert pour votre sinistre (${ref}) au ${it.address}.`;
  const introHtml = it.is_redrop
    ? `Après examen du rapport de la première intervention, un <b>second passage d'expert</b> est nécessaire pour votre sinistre (${esc(ref)}) au <b>${esc(it.address)}</b>.`
    : `${esc(by)} a missionné un expert pour votre sinistre (${esc(ref)}) au <b>${esc(it.address)}</b>.`;
  return {
    subject: it.is_redrop ? `Votre ${ref} : second passage, choisissez vos disponibilités` : `Votre ${ref} : choisissez vos disponibilités`,
    html: frame("Choisissez vos disponibilités", `<p>${esc(hello)}</p>
<p>${introHtml}</p>
<p>Pour organiser sa visite, merci d'indiquer <b>3 créneaux</b> qui vous conviennent et de compléter les informations manquantes. Si vous préférez, vous pouvez aussi demander à être rappelé.</p>
<p style="text-align:center;margin:24px 0"><a href="${esc(link)}" style="background:#1e3a8a;color:#ffffff;text-decoration:none;padding:12px 22px;border-radius:999px;font-weight:bold;display:inline-block">Compléter mon dossier</a></p>
<p style="font-size:13px;color:#6b7280">Ce lien est personnel et valable 7 jours. Si le bouton ne fonctionne pas, copiez cette adresse dans votre navigateur :<br>${esc(link)}</p>
<p>Cordialement,<br>${esc(sign)}</p>`),
    text: `${hello}\n\n${intro}\n`
      + `Merci d'indiquer 3 créneaux et de compléter les informations manquantes, ou de demander à être rappelé :\n${link}\n\n`
      + `Ce lien est personnel et valable 7 jours.\n\nCordialement,\n${sign}`,
  };
}

async function sendMail(it: Item, m: { subject: string; html: string; text: string }) {
  const r = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: { "api-key": Deno.env.get("BREVO_API_KEY")!, "Content-Type": "application/json", accept: "application/json" },
    body: JSON.stringify({
      sender: { email: Deno.env.get("BREVO_SENDER_EMAIL") ?? "noreply@plomi.fr", name: Deno.env.get("BREVO_SENDER_NAME") ?? "PLOMI" },
      to: [{ email: it.email, name: `${it.first_name ?? ""} ${it.last_name ?? ""}`.trim() || undefined }],
      subject: m.subject, htmlContent: m.html, textContent: m.text, tags: ["plomi", `beneficiary-${it.kind}`],
    }),
  });
  if (!r.ok) throw new Error(`Brevo ${r.status} : ${(await r.text()).slice(0, 200)}`);
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Méthode non autorisée" }, 405);
  const body = await req.json().catch(() => ({}));
  const token = String(body?.token ?? "");
  if (!token) return json({ error: "Jeton manquant" }, 401);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: ok } = await db.rpc("cron_token_ok", { p_token: token });
  if (!ok) return json({ error: "Jeton invalide" }, 401);
  if (!Deno.env.get("BREVO_API_KEY")) return json({ error: "BREVO_API_KEY manquante" }, 503);

  const { data: items, error } = await db.rpc("beneficiary_outbox_pending", { p_token: token, p_limit: 100 });
  if (error) return json({ error: error.message }, 500);
  const { data: o } = await db.from("app_settings").select("value").eq("key", "manager_app_origin").maybeSingle();
  const origin = typeof o?.value === "string" ? o.value : null;

  const res = { sent: 0, skipped: 0, failed: 0 };
  const queue = [...(items as Item[] ?? [])];
  const worker = async () => {
    for (let it = queue.shift(); it; it = queue.shift()) {
      try {
        const m = it.email ? build(it, origin) : null;
        if (!m) {
          const why = !it.email ? "Pas d'e-mail" : it.kind === "assigned" ? "Expert plus attribué" : "Lien ou adresse d'application manquant";
          await db.rpc("beneficiary_outbox_done", { p_token: token, p_id: it.id, p_status: it.kind === "completion" ? "error" : "skipped", p_error: why });
          if (it.kind === "completion") res.failed++; else res.skipped++;
          continue;
        }
        await sendMail(it, m);
        await db.rpc("beneficiary_outbox_done", { p_token: token, p_id: it.id, p_status: "sent", p_error: null });
        res.sent++;
      } catch (e) {
        await db.rpc("beneficiary_outbox_done", { p_token: token, p_id: it.id, p_status: "error", p_error: (e as Error).message });
        res.failed++;
      }
    }
  };
  await Promise.all(Array.from({ length: 8 }, worker));
  return json(res);
});
