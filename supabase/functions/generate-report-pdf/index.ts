// PLOMI — generate-report-pdf (F54)
// Fabrique le PDF du rapport RDF d'un mandat, le range dans le stockage
// (documents/rapports/<mandat>/rapport_<rapport>.pdf), remplit rdf_reports.pdf_url
// et trace le fichier dans la table documents.
// Appel : POST { "report_id": "<uuid>" }   (JWT de l'utilisateur obligatoire)
// Autorisé : l'expert auteur du rapport, ou un gestionnaire_assurance.
// v3 : section Synthèse (hypothèses, préconisations et réserves, conclusion).
// v4 : section Annexes (médias de l'éditeur : titre, commentaire, cible de précision).
// v5 : étapes déclarées non pertinentes par l'expert (rdf_reports.skipped_steps) ; synthèse dans l'ordre
//      hypothèses, conclusion, préconisations et réserves.
// v6 : n° de dossier / suivi de l'assureur (mandates.insurer_file_number) sous la référence, en haut à droite.
// v9 : présence vérifiée (code e-mail ou décharge) et accord du bénéficiaire aux investigations destructives (RDFS).
// v10 : les médias capturés (report_media) sont placés sous leur pièce (même étape et même pièce) ;
//       seuls les médias non rattachés à une pièce du rapport restent en Annexes.
// v11 : un média avec un titre d'annexe reste sous sa pièce (taille réduite) et est aussi repris
//       en Annexes en taille maximale (pleine page) pour une meilleure lisibilité.
// v12 : orientation EXIF respectée (photos iPhone verticales), images intégrées une seule fois,
//       mise en page plus lisible (bandeau par pièce, constats en liste, médias 2 par ligne, légendes).
// v13 : « Résumé du rapport » avant les constats : une carte colorée par étape d'inspection (statut,
//       nombre de pièces, nombre de médias, constat clé), inspections réalisées en une phrase, conclusion.
// v14 : vidéos consultables depuis le PDF : lien court (table short_links, Edge Function l) valable 30 jours,
//       QR code et lien cliquable dans l'encadré de la vidéo.
// v15 : la synthèse reste d'un seul tenant (passe entière à la page suivante si elle ne tient pas).
// v16 : photo d'annexe sans commentaire : plus de saut de page (titre seul + photo sur la page suivante).
// v17 : mode interne pour le PDF figé du super archivage (appel par freeze-mandate-pdf avec le jeton des
//       tâches planifiées) : pas d'utilisateur, pas de lien court vidéo (vidéos conservées à part 5 ans).
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { PDFDocument, StandardFonts, rgb, degrees, PDFFont, PDFPage, PDFImage, PDFName, PDFString } from "npm:pdf-lib@1.17.1";
import qrcode from "npm:qrcode-generator@1.4.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const STEPS: Record<number, string> = {
  1: "1. Inspection visuelle",
  2: "2. Colorant et fluorine",
  3: "3. Gaz traceur",
  4: "4. Relevé de sonde",
};
const TYPES: Record<string, string> = { visio: "Visio-expertise", rdf: "RDF", rdfs: "RDFS" };
const BLUE = rgb(0.118, 0.227, 0.541); // #1e3a8a
const GREY = rgb(0.39, 0.45, 0.55);
const DARK = rgb(0.06, 0.09, 0.16);
const RED = rgb(0.86, 0.15, 0.15);
const LIGHT = rgb(0.93, 0.95, 0.98);
const LINE = rgb(0.85, 0.87, 0.9);

// Orientation EXIF d'un JPEG (1 = normale, 3 = 180°, 6 = 90° horaire, 8 = 90° anti-horaire)
const exifOrientation = (b: Uint8Array): number => {
  if (b[0] !== 0xff || b[1] !== 0xd8) return 1;
  let i = 2;
  while (i + 4 < b.length) {
    if (b[i] !== 0xff) return 1;
    const marker = b[i + 1], len = (b[i + 2] << 8) | b[i + 3];
    if (marker === 0xe1 && b[i + 4] === 0x45 && b[i + 5] === 0x78 && b[i + 6] === 0x69 && b[i + 7] === 0x66) {
      const t = i + 10, le = b[t] === 0x49;
      const u16 = (o: number) => le ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];
      const u32 = (o: number) => le ? (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0 : ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0;
      const ifd = t + u32(t + 4), n = u16(ifd);
      for (let k = 0; k < n; k++) {
        const e = ifd + 2 + k * 12;
        if (u16(e) === 0x0112) { const v = u16(e + 8); return v >= 1 && v <= 8 ? v : 1; }
      }
      return 1;
    }
    if (marker === 0xda) return 1;
    i += 2 + len;
  }
  return 1;
};

// Bucket "documents" privé : chemin interne d'un lien public historique, et lien signé temporaire
const storagePath = (u: string) => {
  const m = String(u ?? "").split("?")[0].match(/\/storage\/v1\/object\/(?:public|sign|authenticated)\/documents\/(.+)$/);
  return m ? decodeURIComponent(m[1]) : null;
};
const SEVEN_DAYS = 7 * 24 * 3600;
const VIDEO_LINK_DAYS = 30;
const randomCode = () => {
  const A = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
  const b = crypto.getRandomValues(new Uint8Array(10));
  return Array.from(b, (x) => A[x % A.length]).join("");
};

const fmtDate = (d?: string | null) => {
  if (!d) return "–";
  const x = new Date(d);
  return x.toLocaleString("fr-FR", { timeZone: "Europe/Paris", dateStyle: "short", timeStyle: "short" });
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Méthode non autorisée" }, 405);

  try {
    const { report_id, internal_token } = await req.json().catch(() => ({}));
    if (!report_id) return json({ error: "report_id manquant" }, 400);

    const url = Deno.env.get("SUPABASE_URL")!;
    const authHeader = req.headers.get("Authorization") ?? "";
    const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: authHeader } },
    });
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

    // v17 : appel interne (tâche planifiée) : jeton vérifié en base, aucun utilisateur
    let archiveMode = false;
    if (internal_token) {
      const { data: ok } = await admin.rpc("cron_token_ok", { p_token: internal_token });
      if (ok !== true) return json({ error: "Jeton invalide" }, 401);
      archiveMode = true;
    }
    const { data: u } = archiveMode ? { data: null } : await asUser.auth.getUser();
    const userId: string | null = archiveMode ? null : (u?.user?.id ?? null);
    if (!archiveMode && !userId) return json({ error: "Utilisateur non connecté" }, 401);

    // ---- Données
    const { data: report, error: eR } = await admin.from("rdf_reports").select("*").eq("id", report_id).single();
    if (eR || !report) return json({ error: "Rapport introuvable" }, 404);

    const { data: profile } = userId
      ? await admin.from("user_profiles").select("role,organization_id").eq("id", userId).maybeSingle()
      : { data: null };
    const { data: mOrg } = await admin.from("mandates").select("insurance_org_id").eq("id", report.mandate_id).maybeSingle();
    const allowed = archiveMode || report.created_by === userId ||
      (profile?.role === "gestionnaire_assurance" && !!profile?.organization_id && profile.organization_id === mOrg?.insurance_org_id);
    if (!allowed) return json({ error: "Accès refusé" }, 403);

    const { data: m } = await admin.from("mandates").select("*").eq("id", report.mandate_id).single();
    const [{ data: ben }, { data: exp }, { data: org }, { data: rooms }, { data: medias }] = await Promise.all([
      m?.beneficiary_id
        ? admin.from("beneficiaries").select("first_name,last_name,mobile_phone,email").eq("id", m.beneficiary_id).maybeSingle()
        : Promise.resolve({ data: null }),
      m?.assigned_expert_id
        ? admin.from("experts_with_profiles").select("first_name,last_name,company_name,phone,email").eq("id", m.assigned_expert_id).maybeSingle()
        : Promise.resolve({ data: null }),
      m?.insurance_org_id
        ? admin.from("organizations").select("name,logo_url").eq("id", m.insurance_org_id).maybeSingle()
        : Promise.resolve({ data: null }),
      admin.from("rdf_report_rooms").select("*").eq("report_id", report_id).order("step").order("position"),
      admin.from("report_media").select("*").eq("mandate_id", report.mandate_id).order("created_at"),
    ]);

    // ---- PDF
    const pdf = await PDFDocument.create();
    pdf.setTitle(`Rapport ${m?.reference ?? ""}`);
    pdf.setAuthor("PLOMI");
    pdf.setCreationDate(new Date());
    const font = await pdf.embedFont(StandardFonts.Helvetica);
    const bold = await pdf.embedFont(StandardFonts.HelveticaBold);

    // Caractères non supportés par la police standard -> remplacés
    const safe = (f: PDFFont, s: string) =>
      [...String(s ?? "")].map((c) => { try { f.encodeText(c); return c; } catch { return c === "\n" ? " " : "?"; } }).join("");

    const W = 595.28, H = 841.89, M = 48;
    let page: PDFPage = pdf.addPage([W, H]);
    let y = H - M;
    const newPage = () => { page = pdf.addPage([W, H]); y = H - M; };
    const need = (h: number) => { if (y - h < M + 20) newPage(); };

    const wrap = (text: string, f: PDFFont, size: number, maxW: number) => {
      const out: string[] = [];
      for (const para of safe(f, text).split(/\r?\n/)) {
        let line = "";
        for (const w of para.split(/\s+/)) {
          const t = line ? line + " " + w : w;
          if (f.widthOfTextAtSize(t, size) > maxW && line) { out.push(line); line = w; } else line = t;
        }
        out.push(line);
      }
      return out;
    };
    const text = (s: string, o: { size?: number; f?: PDFFont; color?: any; x?: number; maxW?: number; gap?: number } = {}) => {
      const size = o.size ?? 10, f = o.f ?? font, x = o.x ?? M, maxW = o.maxW ?? W - 2 * M;
      for (const l of wrap(s, f, size, maxW)) {
        need(size + 4);
        page.drawText(l, { x, y: y - size, size, font: f, color: o.color ?? DARK });
        y -= size + (o.gap ?? 4);
      }
    };
    const rule = () => { need(10); page.drawLine({ start: { x: M, y: y - 4 }, end: { x: W - M, y: y - 4 }, thickness: 0.5, color: LINE }); y -= 12; };
    const kv = (k: string, v: string) => {
      need(14);
      page.drawText(safe(bold, k), { x: M, y: y - 10, size: 9.5, font: bold, color: GREY });
      const lines = wrap(v || "–", font, 9.5, W - 2 * M - 130);
      lines.forEach((l, i) => { if (i) { need(13); } page.drawText(l, { x: M + 130, y: y - 10, size: 9.5, font, color: DARK }); y -= 13; });
      y -= 1;
    };
    type Pic = { img: PDFImage; orient: number };
    const picCache = new Map<string, Promise<Pic>>();
    const loadImage = (p: string): Promise<Pic> => {
      if (!picCache.has(p)) picCache.set(p, (async () => {
        const sp = storagePath(p);
        let bytes: Uint8Array;
        if (sp) {
          const { data: blob, error: eD } = await admin.storage.from("documents").download(sp);
          if (eD || !blob) throw new Error();
          bytes = new Uint8Array(await blob.arrayBuffer());
        } else {
          const res = await fetch(p);
          if (!res.ok) throw new Error();
          bytes = new Uint8Array(await res.arrayBuffer());
        }
        const isPng = bytes[0] === 0x89 && bytes[1] === 0x50;
        const isJpg = bytes[0] === 0xff && bytes[1] === 0xd8;
        if (!isPng && !isJpg) throw new Error();
        return isPng ? { img: await pdf.embedPng(bytes), orient: 1 } : { img: await pdf.embedJpg(bytes), orient: exifOrientation(bytes) };
      })());
      return picCache.get(p)!;
    };
    // Taille affichée (largeur, hauteur) une fois l'orientation appliquée
    const dispSize = (pic: Pic) => {
      const side = [5, 6, 7, 8].includes(pic.orient);
      return side ? { w: pic.img.height, h: pic.img.width } : { w: pic.img.width, h: pic.img.height };
    };
    // Dessine la photo dans un cadre (coin haut-gauche X, Ytop) et renvoie la taille affichée
    const drawPic = (pic: Pic, X: number, Ytop: number, maxW: number, maxH: number, md?: any) => {
      const d = dispSize(pic);
      const s = Math.min(maxW / d.w, maxH / d.h);
      const dw = d.w * s, dh = d.h * s, Y = Ytop - dh;
      const o = pic.orient;
      if (o === 6 || o === 5) page.drawImage(pic.img, { x: X, y: Y + dh, width: dh, height: dw, rotate: degrees(-90) });
      else if (o === 8 || o === 7) page.drawImage(pic.img, { x: X + dw, y: Y, width: dh, height: dw, rotate: degrees(90) });
      else if (o === 3 || o === 4) page.drawImage(pic.img, { x: X + dw, y: Y + dh, width: dw, height: dh, rotate: degrees(180) });
      else page.drawImage(pic.img, { x: X, y: Y, width: dw, height: dh });
      page.drawRectangle({ x: X, y: Y, width: dw, height: dh, borderColor: LINE, borderWidth: 0.5 });
      if (md && md.target_x !== null && md.target_y !== null && md.target_x !== undefined) {
        const cx = X + dw * Number(md.target_x) / 100, cy = Ytop - dh * Number(md.target_y) / 100;
        const r = Math.max(8, Math.min(14, dw / 20));
        page.drawCircle({ x: cx, y: cy, size: r, borderColor: RED, borderWidth: 2 });
        page.drawLine({ start: { x: cx - r * 1.5, y: cy }, end: { x: cx + r * 1.5, y: cy }, thickness: 1.5, color: RED });
        page.drawLine({ start: { x: cx, y: cy - r * 1.5 }, end: { x: cx, y: cy + r * 1.5 }, thickness: 1.5, color: RED });
      }
      return { dw, dh };
    };
    // Section : titre bleu souligné
    const section = (t: string) => {
      need(40);
      y -= 6;
      text(t, { size: 14, f: bold, color: BLUE, gap: 3 });
      page.drawLine({ start: { x: M, y: y }, end: { x: W - M, y: y }, thickness: 1.2, color: BLUE });
      y -= 10;
    };

    // v14 : lien cliquable (annotation URI) sur une zone de la page
    const addLink = (x: number, y0: number, w: number, h: number, uri: string) => {
      const annot = pdf.context.obj({
        Type: "Annot", Subtype: "Link", Rect: [x, y0, x + w, y0 + h], Border: [0, 0, 0],
        A: { Type: "Action", S: "URI", URI: PDFString.of(uri) },
      });
      const ref = pdf.context.register(annot);
      const annots = page.node.lookup(PDFName.of("Annots"));
      if (annots) (annots as any).push(ref); else page.node.set(PDFName.of("Annots"), pdf.context.obj([ref]));
    };
    // v14 : QR code dessiné en carrés vectoriels
    const drawQR = (data: string, X: number, Ytop: number, size: number) => {
      const q = qrcode(0, "M"); q.addData(data); q.make();
      const n = q.getModuleCount(), cell = size / (n + 2);
      page.drawRectangle({ x: X, y: Ytop - size, width: size, height: size, color: rgb(1, 1, 1) });
      for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c))
        page.drawRectangle({ x: X + (c + 1) * cell, y: Ytop - (r + 2) * cell, width: cell + 0.05, height: cell + 0.05, color: DARK });
    };
    // v14 : lien court de 30 jours vers la vidéo (créé une fois par vidéo et par génération)
    const videoLinks = new Map<string, Promise<string | null>>();
    const videoLink = (md: any): Promise<string | null> => {
      if (archiveMode) return Promise.resolve(null); // v17 : vidéo conservée à part, pas de lien de 30 jours
      if (!videoLinks.has(md.id)) videoLinks.set(md.id, (async () => {
        const sp = storagePath(md.file_url);
        if (!sp) return md.file_url || null;
        const code = randomCode();
        const { error } = await admin.from("short_links").insert({
          code, bucket: "documents", path: sp, file_name: null, created_by: userId,
          expires_at: new Date(Date.now() + VIDEO_LINK_DAYS * 86400000).toISOString(),
        });
        return error ? null : `${url}/functions/v1/l?c=${code}`;
      })());
      return videoLinks.get(md.id)!;
    };
    // v14 : encadré vidéo (QR + lien cliquable) ; renvoie la hauteur utilisée
    const VIDEO_H = 96;
    const drawVideo = (link: string | null, X: number, Ytop: number, w: number) => {
      page.drawRectangle({ x: X, y: Ytop - VIDEO_H, width: w, height: VIDEO_H, color: LIGHT, borderColor: LINE, borderWidth: 0.5 });
      const qs = 80;
      if (link) drawQR(link, X + 8, Ytop - 8, qs);
      const tx = X + (link ? qs + 18 : 12);
      page.drawSvgPath("M0 0 L0 12 L10 6 Z", { x: tx, y: Ytop - 14, color: BLUE });
      page.drawText(safe(bold, "Vidéo"), { x: tx + 16, y: Ytop - 24, size: 11, font: bold, color: BLUE });
      if (link) {
        page.drawText(safe(bold, "Voir la vidéo"), { x: tx, y: Ytop - 44, size: 10, font: bold, color: rgb(0.145, 0.388, 0.922) });
        const lw = bold.widthOfTextAtSize("Voir la vidéo", 10);
        page.drawLine({ start: { x: tx, y: Ytop - 46 }, end: { x: tx + lw, y: Ytop - 46 }, thickness: 0.6, color: rgb(0.145, 0.388, 0.922) });
        addLink(tx, Ytop - 48, lw, 14, link);
        addLink(X + 8, Ytop - 8 - qs, qs, qs, link);
        wrap(`Scannez le QR code ou cliquez. Lien valable ${VIDEO_LINK_DAYS} jours.`, font, 7.5, w - (tx - X) - 8)
          .forEach((l, i) => page.drawText(l, { x: tx, y: Ytop - 62 - i * 9, size: 7.5, font, color: GREY }));
      } else {
        page.drawText(safe(font, archiveMode ? "Vidéo conservée 5 ans, fournie sur demande" : "Consultable dans l'application"), { x: tx, y: Ytop - 44, size: 8.5, font, color: GREY });
      }
      return VIDEO_H;
    };

    // En-tête
    page.drawRectangle({ x: 0, y: H - 70, width: W, height: 70, color: BLUE });
    page.drawText("PLOMI", { x: M, y: H - 42, size: 22, font: bold, color: rgb(1, 1, 1) });
    page.drawText(safe(font, "Rapport d'intervention"), { x: M, y: H - 60, size: 11, font, color: rgb(0.85, 0.89, 1) });
    const ref = safe(bold, m?.reference ?? "");
    page.drawText(ref, { x: W - M - bold.widthOfTextAtSize(ref, 14), y: H - 42, size: 14, font: bold, color: rgb(1, 1, 1) });
    // v6 : n° de dossier / suivi de l'assureur (fourni dans son fichier CSV), sous la référence
    if (m?.insurer_file_number) {
      const fileNo = safe(font, `Dossier assureur : ${m.insurer_file_number}`);
      page.drawText(fileNo, { x: W - M - font.widthOfTextAtSize(fileNo, 10), y: H - 58, size: 10, font, color: rgb(0.85, 0.89, 1) });
    }
    y = H - 92;

    section("Mandat");
    kv("Référence", m?.reference ?? "–");
    if (m?.insurer_file_number) kv("N° dossier assureur", String(m.insurer_file_number));
    kv("Type", TYPES[m?.mandate_type] ?? m?.mandate_type ?? "–");
    kv("Sinistre", Array.isArray(m?.sinister_type) ? m.sinister_type.join(", ") : (m?.sinister_type ?? "–"));
    kv("Adresse", [m?.address_line_1, m?.address_line_2, [m?.postal_code, m?.city].filter(Boolean).join(" ")].filter(Boolean).join(", "));
    // v8 : assureur donneur d'ordre (table insurers), ou entreprise tierce ; l'organisation de gestion reste « Mandataire »
    const insurerName = m?.insurer_id
      ? (await admin.from("insurers").select("name").eq("id", m.insurer_id).maybeSingle()).data?.name
      : (m?.requester_company_name || null);
    if (insurerName) kv(m?.insurer_id ? "Assureur" : "Donneur d'ordre", String(insurerName));
    kv("Mandataire", org?.name ?? "–");
    kv("Bénéficiaire", ben ? `${ben.first_name ?? ""} ${ben.last_name ?? ""}`.trim() : "–");
    kv("Expert", exp ? `${exp.first_name ?? ""} ${exp.last_name ?? ""}`.trim() + (exp.company_name ? ` — ${exp.company_name}` : "") : "–");
    kv("Intervention", `Démarrée le ${fmtDate(m?.started_at)} · rapport envoyé le ${fmtDate(report.submitted_at)}`);
    kv("Statut du rapport", report.status === "validated" ? "Validé" : "Envoyé, en attente de validation");
    // v9 : vérification de présence de l'expert chez le bénéficiaire
    if (m?.presence_verified_at) {
      // v17 : méthode « gestionnaire » (secours si l'envoi d'e-mails est indisponible)
      const PRES: Record<string, string> = { decharge: "Décharge (bénéficiaire sans e-mail)", gestionnaire: "Validée par le gestionnaire (appel téléphonique)" };
      kv("Présence vérifiée", `${PRES[m.presence_method] ?? "Code envoyé par e-mail au bénéficiaire"} · ${fmtDate(m.presence_verified_at)}`);
    }
    y -= 6;

    // v9 : accord du bénéficiaire aux investigations destructives (RDFS, CGU art. 7.7)
    const { data: consents } = await admin.from("destructive_consents")
      .select("signatory_name,signatory_role,works,consent_text,consent_version,consented_at")
      .eq("mandate_id", report.mandate_id).order("consented_at");
    if (consents?.length) {
      const ROLES: Record<string, string> = { beneficiaire: "Bénéficiaire", occupant: "Occupant", representant: "Représentant" };
      section("Accord pour investigations destructives");
      for (const c of consents) {
        need(60);
        kv("Signataire", `${c.signatory_name} (${ROLES[c.signatory_role] ?? c.signatory_role})`);
        kv("Accord donné le", fmtDate(c.consented_at));
        kv("Travaux autorisés", c.works);
        text(`« ${c.consent_text} »`, { size: 9, color: GREY });
        text(`Texte d'accord version ${c.consent_version}, recueilli sur l'appareil de l'expert.`, { size: 8, color: GREY });
        y -= 4;
      }
      y -= 6;
    }

    // v10/v12 : médias capturés (éditeur) — vignettes 2 par ligne avec légende, ou pleine page en annexe
    const norm = (v: unknown) => String(v ?? "").trim().toLowerCase();
    const placed = new Set<string>();
    const CAP = 9;
    const captionLines = (md: any, title: string | null, maxW: number) => {
      const out: { t: string; f: PDFFont; c: any }[] = [];
      if (title) for (const l of wrap(title, bold, CAP, maxW)) out.push({ t: l, f: bold, c: DARK });
      if (md.comment) for (const l of wrap(md.comment, font, CAP, maxW)) out.push({ t: l, f: font, c: GREY });
      return out;
    };
    const mediaGrid = async (list: { md: any; title: string | null }[]) => {
      const gap = 14, cw = (W - 2 * M - gap) / 2, maxH = 250;
      for (let i = 0; i < list.length; i += 2) {
        const row = list.slice(i, i + 2);
        const cells = await Promise.all(row.map(async ({ md, title }) => {
          let pic: Pic | null = null;
          const isVideo = md.media_type === "video";
          if (!isVideo) { try { pic = await loadImage(md.file_url); } catch { pic = null; } }
          const link = isVideo ? await videoLink(md) : null;
          let h = isVideo ? VIDEO_H : 40;
          if (pic) { const d = dispSize(pic); h = d.h * Math.min(cw / d.w, maxH / d.h); }
          const cap = captionLines(md, title, cw);
          return { md, pic, h, cap, isVideo, link };
        }));
        const rowH = Math.max(...cells.map((c) => c.h + 6 + c.cap.length * (CAP + 3)));
        need(rowH + 10);
        const top = y;
        cells.forEach((c, k) => {
          const X = M + k * (cw + gap);
          let yy = top;
          if (c.pic) {
            const { dh } = drawPic(c.pic, X, yy, cw, maxH, c.md);
            yy -= dh + 6;
          } else if (c.isVideo) {
            yy -= drawVideo(c.link, X, yy, cw) + 6;
          } else {
            page.drawRectangle({ x: X, y: yy - 34, width: cw, height: 34, color: LIGHT });
            const msg = c.md.media_type === "video" ? "Vidéo jointe au dossier (consultable dans l'application)" : "Photo non intégrable (format non pris en charge)";
            page.drawText(safe(font, msg), { x: X + 8, y: yy - 21, size: 8.5, font, color: GREY });
            yy -= 40;
          }
          for (const l of c.cap) { page.drawText(l.t, { x: X, y: yy - CAP, size: CAP, font: l.f, color: l.c }); yy -= CAP + 3; }
        });
        y = top - rowH - 10;
      }
    };
    const annexPage = async (md: any, title: string) => {
      const maxW = W - 2 * M;
      text(title, { size: 11, f: bold });
      y -= 4;
      if (md.media_type === "video") {
        const link = await videoLink(md);
        need(VIDEO_H + 8);
        y -= drawVideo(link, M, y, Math.min(320, W - 2 * M)) + 8;
      } else {
        try {
          const pic = await loadImage(md.file_url);
          const commentH = md.comment ? wrap(md.comment, font, 10, maxW).length * 14 + 10 : 0;
          const maxH = Math.max(200, y - (M + 20) - commentH - 12); // v16 : marge pour que need() ne renvoie pas l'image seule à la page suivante
          const d = dispSize(pic);
          const s = Math.min(maxW / d.w, maxH / d.h);
          need(d.h * s + 8);
          const X = M + (maxW - d.w * s) / 2;
          const { dh } = drawPic(pic, X, y, maxW, maxH, md);
          y -= dh + 8;
        } catch {
          text("Photo non intégrable (format non pris en charge).", { size: 9, color: GREY });
        }
      }
      if (md.comment) text("Commentaire : " + md.comment, { size: 10, color: GREY });
      y -= 10;
    };

    // v13 : Résumé du rapport — 4 cartes (une par étape), puis la conclusion
    {
      const skippedSet = new Set<number>((report.skipped_steps ?? []).map(Number));
      const COLORS: Record<number, any> = {
        1: rgb(0.145, 0.388, 0.922), // bleu
        2: rgb(0.851, 0.467, 0.024), // orange (colorant / fluorine)
        3: rgb(0.051, 0.580, 0.533), // vert d'eau (gaz)
        4: rgb(0.486, 0.227, 0.929), // violet (sonde)
      };
      const SHORT: Record<number, string> = { 1: "Inspection visuelle", 2: "Colorant et fluorine", 3: "Gaz traceur", 4: "Relevé de sonde" };
      const LOW: Record<number, string> = { 1: "visuelle", 2: "au colorant et à la fluorine", 3: "au gaz traceur", 4: "à la sonde" };
      const roomsOf = (n: number) => (rooms ?? []).filter((r: any) => Number(r.step) === n);
      const mediaOf = (n: number) => (medias ?? []).filter((md: any) => Number(md.step) === n);
      const done = [1, 2, 3, 4].filter((n) => !skippedSet.has(n) && (roomsOf(n).length > 0 || mediaOf(n).length > 0));
      const keyFact = (n: number) => {
        const rs = roomsOf(n);
        if (!rs.length) return "";
        if (n <= 2) { const k = rs.filter((r: any) => r.infiltration === true).length; return k ? `Infiltration : ${k} pièce${k > 1 ? "s" : ""}` : "Aucune infiltration"; }
        if (n === 3) { const k = rs.filter((r: any) => r.gaz_detecte === true).length; return k ? `Gaz détecté : ${k} pièce${k > 1 ? "s" : ""}` : "Gaz non détecté"; }
        const vals = rs.map((r: any) => Number(r.sonde_percent)).filter((v: number) => !isNaN(v));
        return vals.length ? `Humidité max : ${Math.max(...vals)} %` : "";
      };

      section("Résumé du rapport");
      const phrase = done.length === 0
        ? "Aucune inspection renseignée."
        : done.length === 1
          ? `Inspection ${LOW[done[0]]} uniquement.`
          : `Inspections réalisées : ${done.map((n) => SHORT[n].toLowerCase()).join(", ")}.`;
      text(phrase, { size: 10.5, f: bold, gap: 8 });

      const gap = 10, cw = (W - 2 * M - 3 * gap) / 4, ch = 112;
      need(ch + 10);
      const top = y;
      [1, 2, 3, 4].forEach((n, k) => {
        const X = M + k * (cw + gap);
        const active = done.includes(n);
        const col = active ? COLORS[n] : rgb(0.6, 0.63, 0.68);
        const bg = active ? LIGHT : rgb(0.96, 0.96, 0.97);
        page.drawRectangle({ x: X, y: top - ch, width: cw, height: ch, color: bg, borderColor: active ? col : LINE, borderWidth: active ? 1 : 0.5 });
        page.drawRectangle({ x: X, y: top - 26, width: cw, height: 26, color: col });
        page.drawText(String(n), { x: X + 8, y: top - 19, size: 14, font: bold, color: rgb(1, 1, 1) });
        const nameLines = wrap(SHORT[n], bold, 8.5, cw - 30);
        nameLines.slice(0, 2).forEach((l, i) => page.drawText(l, { x: X + 24, y: top - (nameLines.length > 1 ? 11 : 16) - i * 10, size: 8.5, font: bold, color: rgb(1, 1, 1) }));
        let yy = top - 42;
        const status = active ? "Réalisée" : (skippedSet.has(n) ? "Non pertinente" : "Non réalisée");
        page.drawText(safe(bold, status), { x: X + 8, y: yy, size: 10, font: bold, color: active ? col : GREY });
        yy -= 18;
        const nr = roomsOf(n).length, nm = mediaOf(n).length;
        page.drawText(safe(font, `${nr} pièce${nr > 1 ? "s" : ""}`), { x: X + 8, y: yy, size: 9.5, font, color: active ? DARK : GREY });
        yy -= 13;
        page.drawText(safe(font, `${nm} média${nm > 1 ? "s" : ""}`), { x: X + 8, y: yy, size: 9.5, font, color: active ? DARK : GREY });
        yy -= 15;
        const kf = active ? keyFact(n) : "";
        if (kf) wrap(kf, font, 8, cw - 16).slice(0, 2).forEach((l, i) => page.drawText(l, { x: X + 8, y: yy - i * 10, size: 8, font, color: GREY }));
      });
      y = top - ch - 16;

      // Conclusion mise en avant
      const concl = report.rapport_conclusions || "Pas de conclusion.";
      const lines = wrap(concl, font, 10.5, W - 2 * M - 24);
      const bh = 30 + lines.length * 14;
      need(bh + 10);
      page.drawRectangle({ x: M, y: y - bh, width: W - 2 * M, height: bh, color: LIGHT });
      page.drawRectangle({ x: M, y: y - bh, width: 3, height: bh, color: BLUE });
      page.drawText(safe(bold, "Conclusion"), { x: M + 12, y: y - 16, size: 10, font: bold, color: BLUE });
      lines.forEach((l, i) => page.drawText(l, { x: M + 12, y: y - 32 - i * 14, size: 10.5, font, color: DARK }));
      y -= bh + 10;
      text("Le détail des constats par pièce, la synthèse complète et les annexes suivent.", { size: 8.5, color: GREY, gap: 10 });
    }

    // Pièces par étape
    section("Constats par pièce");
    if (!rooms?.length) text("Aucune pièce renseignée.", { color: GREY });

    // Les étapes non pertinentes sont indiquées dans les cartes du résumé (v13)

    for (const r of rooms ?? []) {
      need(90);
      y -= 4;
      // Bandeau de la pièce
      const head = safe(bold, `${STEPS[r.step] ?? "Étape " + r.step} — ${[r.room, r.wall, r.matiere].filter(Boolean).join(" · ")}`);
      page.drawRectangle({ x: M, y: y - 22, width: W - 2 * M, height: 22, color: LIGHT });
      page.drawRectangle({ x: M, y: y - 22, width: 3, height: 22, color: BLUE });
      page.drawText(head, { x: M + 10, y: y - 15, size: 11, font: bold, color: BLUE });
      y -= 30;
      const c: string[] = [];
      if (r.step <= 2 && r.infiltration !== null) c.push(r.infiltration ? "Infiltration constatée" : "Infiltration non constatée");
      if (r.moisissure) c.push("Présence de moisissure");
      if (r.peinture_endommagee) c.push("Peinture ou revêtement endommagé");
      if (r.step === 3 && r.gaz_detecte !== null) c.push(r.gaz_detecte ? "Gaz détecté" : "Gaz non détecté");
      if (r.sonde_type) c.push(`Sonde ${r.sonde_type === "picot" ? "à picot" : "à boule"} : ${r.sonde_percent ?? "–"} %`);
      text("Constats", { size: 9.5, f: bold, color: GREY, gap: 3 });
      if (!c.length) text("Aucun constat coché", { size: 10, x: M + 8, color: GREY });
      for (const it of c) text("•  " + it, { size: 10, x: M + 8, gap: 3 });
      if (r.commentaire) {
        y -= 3;
        text("Commentaire de l'expert", { size: 9.5, f: bold, color: GREY, gap: 3 });
        text(r.commentaire, { size: 10, x: M + 8 });
      }
      y -= 4;

      // Photos historiques de la pièce : 3 par ligne, orientation respectée
      const photos: string[] = r.photos ?? [];
      const pw = (W - 2 * M - 2 * 10) / 3, ph = pw * 1.33;
      let col = 0;
      for (const p of photos) {
        try {
          const pic = await loadImage(p);
          if (col === 0) need(ph + 8);
          drawPic(pic, M + col * (pw + 10), y, pw, ph);
          col = (col + 1) % 3;
          if (col === 0) y -= ph + 8;
        } catch {
          if (col !== 0) { y -= ph + 8; col = 0; }
          text("Photo non intégrable (format non pris en charge).", { size: 8, color: GREY });
        }
      }
      if (col !== 0) y -= ph + 8;

      // v10 : médias capturés pour cette étape et cette pièce, placés sous la pièce
      const own = (medias ?? []).filter((md: any) =>
        !placed.has(md.id) && Number(md.step) === Number(r.step) && norm(md.room) !== "" && norm(md.room) === norm(r.room));
      if (own.length) {
        y -= 2;
        need(300); // garde le titre avec la première ligne de vignettes
        text(`Médias (${own.length})`, { size: 9.5, f: bold, color: GREY, gap: 5 });
        own.forEach((md: any) => placed.add(md.id));
        await mediaGrid(own.map((md: any, i: number) => ({
          md,
          title: norm(md.annex_title) ? `${String(md.annex_title).trim()} — agrandie en annexe` : `${md.media_type === "video" ? "Vidéo" : "Photo"} ${i + 1}`,
        })));
      }
      y -= 6;
    }

    // Synthèse (v15 : bloc d'un seul tenant si elle tient sur une page)
    const hyp: string[] = report.hypotheses ?? [];
    {
      const tw = W - 2 * M - 8;
      const lines = (t: string) => wrap(t, font, 10, tw).length;
      const hH = (hyp.length ? hyp.reduce((a, h, i) => a + lines(`${i + 1}. ${h}`), 0) : 1) * 14;
      const total = 40 + 3 * 20 + hH + lines(report.rapport_conclusions || "Pas de conclusion.") * 14
        + lines(report.preconisations_reserves || "Aucune.") * 14 + 16;
      if (total < H - 2 * M - 40) need(total);
    }
    section("Synthèse");
    text("Hypothèses", { size: 11, f: bold, gap: 5 });
    if (!hyp.length) text("Aucune hypothèse.", { size: 10, x: M + 8, color: GREY });
    hyp.forEach((h, i) => text(`${i + 1}. ${h}`, { size: 10, x: M + 8 }));
    y -= 8;
    text("Conclusion", { size: 11, f: bold, gap: 5 });
    text(report.rapport_conclusions || "Pas de conclusion.", { size: 10, x: M + 8 });
    y -= 8;
    text("Préconisations et réserves", { size: 11, f: bold, gap: 5 });
    text(report.preconisations_reserves || "Aucune.", { size: 10, x: M + 8, color: report.preconisations_reserves ? DARK : GREY });

    // Annexes : médias non rattachés à une pièce, et médias titrés (repris en taille maximale)
    const rest = (medias ?? []).filter((md: any) => !placed.has(md.id) || norm(md.annex_title) !== "");
    if (rest.length) {
      let n = 0;
      for (const md of rest) {
        n++;
        const where = [md.step ? STEPS[md.step] : null, md.room].filter(Boolean).join(" — ");
        newPage();
        if (n === 1) section("Annexes");
        await annexPage(md, `Annexe ${n} — ${md.annex_title || (md.media_type === "video" ? "Vidéo" : "Photo")}${where ? ` · ${where}` : ""}`);
      }
    }

    // Pied de page
    const pages = pdf.getPages();
    pages.forEach((pg, i) => {
      const f = safe(font, `PLOMI — ${m?.reference ?? ""} — généré le ${fmtDate(new Date().toISOString())} — page ${i + 1}/${pages.length}`);
      pg.drawText(f, { x: M, y: 24, size: 8, font, color: GREY });
    });

    const bytes = await pdf.save();

    // v17 : mode interne -> fichier temporaire pour freeze-mandate-pdf (qui le fusionne puis le supprime),
    // sans toucher au rapport en service ni à la table documents
    if (archiveMode) {
      const tmp = `archives/tmp/${report.mandate_id}/rapport_${report_id}.pdf`;
      const { error: eT } = await admin.storage.from("documents").upload(tmp, bytes, { contentType: "application/pdf", upsert: true });
      if (eT) return json({ error: "Upload impossible : " + eT.message }, 500);
      return json({ path: tmp, size: bytes.length });
    }

    // ---- Stockage + traçabilité
    const path = `rapports/${report.mandate_id}/rapport_${report_id}.pdf`;
    const { error: eUp } = await admin.storage.from("documents").upload(path, bytes, { contentType: "application/pdf", upsert: true });
    if (eUp) return json({ error: "Upload impossible : " + eUp.message }, 500);
    const pdfUrl = `${url}/storage/v1/object/public/documents/${path}?v=${Date.now()}`;

    await admin.from("rdf_reports").update({ pdf_url: pdfUrl }).eq("id", report_id);
    await admin.from("documents").delete().eq("report_id", report_id).eq("document_type", "rapport_expertise");
    await admin.from("documents").insert({
      mandate_id: report.mandate_id, report_id, uploaded_by_user_id: userId,
      document_type: "rapport_expertise", file_name: `rapport_${m?.reference ?? report_id}.pdf`,
      file_path: path, mime_type: "application/pdf", file_size: bytes.length, is_public: false,
    });

    // Bucket privé : on renvoie un lien signé valable 7 jours (le lien canonique reste en base)
    const { data: signed } = await admin.storage.from("documents").createSignedUrl(path, SEVEN_DAYS);
    return json({ pdf_url: signed?.signedUrl ?? pdfUrl, stored_url: pdfUrl });
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
