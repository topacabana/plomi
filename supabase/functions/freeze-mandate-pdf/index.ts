// PLOMI — freeze-mandate-pdf : PDF figé d'un mandat archivé (super archivage, décisions du 04/12/2026).
// Appelée toutes les 15 minutes par pg_cron avec { token } (jeton du coffre Vault, vérifié en base).
// Pour chaque mandat archivé sans PDF figé (5 par passage) :
//   1. page de garde (mandat, bénéficiaire, expert, présence, accords) ;
//   2. rapport(s) RDF complets avec photos (generate-report-pdf en mode interne) ;
//   3. rapport et devis PDF déposés par l'expert (investigation_reports) ;
//   4. journal complet du mandat (vue mandate_history) en annexe ;
//   5. vidéos copiées à côté (conservées 5 ans, ne peuvent pas entrer dans un PDF).
// Résultat : documents/archives/<organisation>/<mandat>/dossier.pdf, enregistré par mandate_freeze_done.
// Test manuel : POST { token, mandate_id } traite uniquement ce mandat (s'il est archivé).
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { PDFDocument, StandardFonts, rgb, PDFFont, PDFPage } from "npm:pdf-lib@1.17.1";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const db = createClient(URL_SB, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });

const BLUE = rgb(0.118, 0.227, 0.541), GREY = rgb(0.39, 0.45, 0.55), DARK = rgb(0.06, 0.09, 0.16), LINE = rgb(0.88, 0.9, 0.93), LIGHT = rgb(0.93, 0.95, 0.98);
const TYPES: Record<string, string> = { visio: "Visio-expertise", rdf: "RDF", rdfs: "RDFS" };
const STATUS: Record<string, string> = { closed: "Clôturé", cancelled: "Annulé" };
const CLOSURE: Record<string, string> = { completed: "Expertise réalisée", without_follow_up: "Clôture sans suite" };
const PRESENCE: Record<string, string> = {
  code: "Code envoyé par e-mail au bénéficiaire", decharge: "Décharge (bénéficiaire sans e-mail)",
  gestionnaire: "Validée par le gestionnaire (appel téléphonique)",
};
const fmt = (d?: string | null) => d ? new Date(d).toLocaleString("fr-FR", { timeZone: "Europe/Paris", dateStyle: "short", timeStyle: "short" }) : "–";

// Chemin interne d'un fichier du bucket privé « documents » à partir d'un lien enregistré en base
const storagePath = (u: string) => {
  const m = String(u ?? "").split("?")[0].match(/\/storage\/v1\/object\/(?:public|sign|authenticated)\/documents\/(.+)$/);
  return m ? decodeURIComponent(m[1]) : null;
};
const download = async (u: string): Promise<Uint8Array | null> => {
  const sp = storagePath(u);
  if (sp) {
    const { data, error } = await db.storage.from("documents").download(sp);
    return error || !data ? null : new Uint8Array(await data.arrayBuffer());
  }
  if (!/^https?:\/\//.test(u)) {
    const { data, error } = await db.storage.from("documents").download(u);
    return error || !data ? null : new Uint8Array(await data.arrayBuffer());
  }
  const r = await fetch(u);
  return r.ok ? new Uint8Array(await r.arrayBuffer()) : null;
};

// ---------------------------------------------------------------------------------------------
// Page de garde + journal (pdf-lib, même charte que les autres PDF PLOMI)
async function coverAndJournal(m: any, extra: { ben: any; exp: any; insurer: string | null; org: string | null;
  presence: any; consents: any[]; contents: string[]; videos: number; journal: any[] }) {
  const pdf = await PDFDocument.create();
  const font = await pdf.embedFont(StandardFonts.Helvetica), bold = await pdf.embedFont(StandardFonts.HelveticaBold);
  const safe = (f: PDFFont, t: string) => [...String(t ?? "")].map((c) => { try { f.encodeText(c); return c; } catch { return c === "\n" ? " " : "?"; } }).join("");
  const W = 595.28, H = 841.89, M = 48;
  let page: PDFPage = pdf.addPage([W, H]); let y = H - M;
  const wrap = (t: string, f: PDFFont, size: number, maxW: number) => {
    const out: string[] = [];
    for (const para of safe(f, t).split(/\r?\n/)) {
      let line = "";
      for (const w of para.split(/\s+/)) { const x = line ? line + " " + w : w; if (f.widthOfTextAtSize(x, size) > maxW && line) { out.push(line); line = w; } else line = x; }
      out.push(line);
    }
    return out;
  };
  const band = (title: string) => {
    page.drawRectangle({ x: 0, y: H - 70, width: W, height: 70, color: BLUE });
    page.drawText("PLOMI", { x: M, y: H - 42, size: 22, font: bold, color: rgb(1, 1, 1) });
    page.drawText(safe(font, title), { x: M, y: H - 60, size: 11, font, color: rgb(0.85, 0.89, 1) });
    const ref = safe(bold, m.reference ?? "");
    page.drawText(ref, { x: W - M - bold.widthOfTextAtSize(ref, 14), y: H - 42, size: 14, font: bold, color: rgb(1, 1, 1) });
    y = H - 92;
  };
  const need = (h: number, title: string) => { if (y - h < M + 20) { page = pdf.addPage([W, H]); band(title); } };
  const section = (t: string, title: string) => {
    need(40, title); y -= 6;
    page.drawText(safe(bold, t), { x: M, y: y - 14, size: 14, font: bold, color: BLUE }); y -= 18;
    page.drawLine({ start: { x: M, y }, end: { x: W - M, y }, thickness: 1.2, color: BLUE }); y -= 10;
  };
  const kv = (k: string, v: string, title: string) => {
    const lines = wrap(v || "–", font, 9.5, W - 2 * M - 140);
    need(lines.length * 13 + 2, title);
    page.drawText(safe(bold, k), { x: M, y: y - 10, size: 9.5, font: bold, color: GREY });
    lines.forEach((l) => { page.drawText(l, { x: M + 140, y: y - 10, size: 9.5, font, color: DARK }); y -= 13; });
    y -= 1;
  };
  const para = (t: string, title: string, size = 9.5, color = DARK) => {
    for (const l of wrap(t, font, size, W - 2 * M)) { need(size + 4, title); page.drawText(l, { x: M, y: y - size, size, font, color }); y -= size + 4; }
  };

  // ---- Page de garde
  const T1 = "Dossier archivé — document figé";
  band(T1);
  section("Mandat", T1);
  kv("Référence", m.reference, T1);
  if (m.insurer_file_number) kv("N° dossier assureur", String(m.insurer_file_number), T1);
  kv("Type", TYPES[m.mandate_type] ?? m.mandate_type ?? "–", T1);
  kv("Sinistre", Array.isArray(m.sinister_type) ? m.sinister_type.join(", ") : (m.sinister_type ?? "–"), T1);
  kv("Adresse", [m.address_line_1, m.address_line_2, [m.postal_code, m.city].filter(Boolean).join(" ")].filter(Boolean).join(", "), T1);
  if (extra.insurer) kv(m.insurer_id ? "Assureur" : "Donneur d'ordre", extra.insurer, T1);
  kv("Mandataire", extra.org ?? "–", T1);
  kv("Statut final", (STATUS[m.status] ?? m.status) + (m.closure_type ? ` — ${CLOSURE[m.closure_type] ?? m.closure_type}` : ""), T1);
  kv("Dates", `Créé le ${fmt(m.created_at)} · intervention le ${fmt(m.started_at)} · clôturé le ${fmt(m.closed_at ?? m.updated_at)}`, T1);
  section("Personnes", T1);
  kv("Bénéficiaire", extra.ben ? [`${extra.ben.first_name ?? ""} ${extra.ben.last_name ?? ""}`.trim(),
    extra.ben.mobile_phone || extra.ben.landline_phone, extra.ben.email].filter(Boolean).join(" · ") : "–", T1);
  kv("Expert", extra.exp ? `${extra.exp.first_name ?? ""} ${extra.exp.last_name ?? ""}`.trim() + (extra.exp.company_name ? ` — ${extra.exp.company_name}` : "") : "–", T1);
  section("Preuves", T1);
  if (extra.presence) {
    kv("Présence vérifiée", `${PRESENCE[extra.presence.method] ?? extra.presence.method ?? "–"} · ${fmt(extra.presence.verified_at)}`, T1);
    if (extra.presence.reason) kv("Motif", String(extra.presence.reason), T1);
  } else kv("Présence vérifiée", "Non (mandat sans intervention ou visio)", T1);
  kv("Accords destructifs", extra.consents.length ? `${extra.consents.length} accord(s), détaillés dans le rapport` : "Aucun", T1);
  section("Contenu de ce document", T1);
  for (const c of extra.contents) para("•  " + c, T1, 10);
  if (extra.videos) para(`•  ${extra.videos} vidéo(s) conservée(s) à part pendant 5 ans, fournies sur demande`, T1, 10);
  y -= 6;
  para("Ce document a été figé automatiquement au moment de l'archivage du mandat. Il fait foi du dossier pendant la durée de conservation (5 ans après la clôture).", T1, 8.5, GREY);

  // ---- Journal (annexe)
  const coverPages = pdf.getPageCount();
  const T2 = "Annexe — journal complet du mandat";
  page = pdf.addPage([W, H]); band(T2);
  section(`Journal (${extra.journal.length} événement${extra.journal.length > 1 ? "s" : ""})`, T2);
  if (!extra.journal.length) para("Aucun événement enregistré.", T2, 10, GREY);
  const cols = [{ k: "date", w: 82 }, { k: "action", w: 120 }, { k: "statut", w: 120 }, { k: "motif", w: 92 }, { k: "op", w: 85 }];
  for (const r of extra.journal) {
    const val: Record<string, string> = {
      date: fmt(r.created_at), action: r.action_label ?? "",
      statut: r.status_to_label ? `${r.status_from_label ?? "–"} » ${r.status_to_label}` : "–",
      motif: r.motif ?? "–",
      op: `${r.operator_name ?? "–"}${r.operator_role && r.operator_role !== "Système" ? " (" + r.operator_role + ")" : ""}`,
    };
    const cells = cols.map((c) => wrap(val[c.k], font, 8, c.w - 6));
    const h = Math.max(...cells.map((l) => l.length)) * 10 + 6;
    need(h, T2);
    let x = M;
    cols.forEach((c, i) => { cells[i].forEach((l, k) => page.drawText(l, { x: x + 2, y: y - 9 - k * 10, size: 8, font, color: DARK })); x += c.w; });
    y -= h;
    page.drawLine({ start: { x: M, y }, end: { x: W - M, y }, thickness: 0.5, color: LINE });
    y -= 2;
  }
  return { pdf, coverPages };
}

// ---------------------------------------------------------------------------------------------
async function freezeOne(token: string, item: { id: string; organization_id: string }) {
  const { data: m } = await db.from("mandates").select("*").eq("id", item.id).single();
  if (!m) throw new Error("Mandat introuvable");
  if (m.workflow_stage !== "archived") throw new Error("Mandat non archivé");
  const base = `archives/${m.insurance_org_id}/${m.id}`;

  const [{ data: ben }, { data: exp }, { data: org }, { data: ins }, { data: reps }, { data: inv }, { data: pv }, { data: cons }, { data: journal }, { data: vids }] =
    await Promise.all([
      m.beneficiary_id ? db.from("beneficiaries").select("first_name,last_name,mobile_phone,landline_phone,email").eq("id", m.beneficiary_id).maybeSingle() : Promise.resolve({ data: null }),
      m.assigned_expert_id ? db.from("experts").select("first_name,last_name,company_name").eq("id", m.assigned_expert_id).maybeSingle() : Promise.resolve({ data: null }),
      db.from("organizations").select("name").eq("id", m.insurance_org_id).maybeSingle(),
      m.insurer_id ? db.from("insurers").select("name").eq("id", m.insurer_id).maybeSingle() : Promise.resolve({ data: null }),
      db.from("rdf_reports").select("id,status,submitted_at").eq("mandate_id", m.id).not("submitted_at", "is", null).order("submitted_at"),
      db.from("investigation_reports").select("rapport_pdf_url,devis_pdf_url,submitted_at").eq("mandate_id", m.id).order("created_at"),
      db.from("presence_verifications").select("method,verified_at,reason").eq("mandate_id", m.id).not("verified_at", "is", null).maybeSingle(),
      db.from("destructive_consents").select("id").eq("mandate_id", m.id),
      db.from("mandate_history").select("*").eq("mandate_id", m.id).order("created_at"),
      db.from("report_media").select("id,file_url").eq("mandate_id", m.id).eq("media_type", "video"),
    ]);

  const contents: string[] = ["Page de garde (mandat, personnes, preuves)"];
  const parts: Uint8Array[] = [];
  const tmpFiles: string[] = [];

  // Rapport(s) RDF complets, photos comprises
  for (const r of reps ?? []) {
    const res = await fetch(`${URL_SB}/functions/v1/generate-report-pdf`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${Deno.env.get("SUPABASE_ANON_KEY")}` },
      body: JSON.stringify({ report_id: r.id, internal_token: token }),
    });
    const out = await res.json().catch(() => ({}));
    if (!res.ok || !out.path) throw new Error(`Rapport ${r.id} : ${out.error ?? res.status}`);
    tmpFiles.push(out.path);
    const b = await download(out.path);
    if (!b) throw new Error(`Rapport ${r.id} : téléchargement impossible`);
    parts.push(b);
    contents.push(`Rapport d'intervention envoyé le ${fmt(r.submitted_at)}, avec photos et annexes`);
  }
  // Rapport et devis déposés en PDF
  for (const r of inv ?? []) {
    for (const [u, label] of [[r.rapport_pdf_url, "Rapport déposé"], [r.devis_pdf_url, "Devis déposé"]] as const) {
      if (!u) continue;
      const b = await download(u);
      if (!b) throw new Error(`${label} : téléchargement impossible`);
      parts.push(b);
      contents.push(`${label} par l'expert (${fmt(r.submitted_at)})`);
    }
  }
  contents.push(`Annexe : journal complet du mandat (${(journal ?? []).length} événements)`);

  // Vidéos : copiées à côté du PDF (conservées 5 ans)
  let videos = 0;
  for (const v of vids ?? []) {
    const sp = storagePath(v.file_url);
    if (!sp) continue;
    const dest = `${base}/videos/${sp.split("/").pop()}`;
    const { error } = await db.storage.from("documents").copy(sp, dest);
    if (error && !/exists/i.test(error.message)) throw new Error(`Vidéo ${v.id} : ${error.message}`);
    videos++;
  }

  // Assemblage
  const { pdf: out, coverPages } = await coverAndJournal(m, {
    ben, exp, insurer: ins?.name ?? (m.requester_company_name || null), org: org?.name ?? null,
    presence: pv ?? (m.presence_verified_at ? { method: m.presence_method, verified_at: m.presence_verified_at } : null),
    consents: cons ?? [], contents, videos, journal: journal ?? [],
  });
  // Ordre final : garde, rapports, pièces déposées, journal. « out » contient la garde puis le
  // journal : chaque page copiée est insérée juste avant le journal, dans l'ordre.
  const journalPages = out.getPageCount() - coverPages;
  for (const b of parts) {
    const src = await PDFDocument.load(b, { ignoreEncryption: true });
    const pages = await out.copyPages(src, src.getPageIndices());
    for (const p of pages) out.insertPage(out.getPageCount() - journalPages, p);
  }
  out.setTitle(`Dossier archivé ${m.reference}`);
  out.setAuthor("PLOMI");
  const total = out.getPageCount();
  const font = await out.embedFont(StandardFonts.Helvetica);
  out.getPages().forEach((pg, i) => {
    const { width } = pg.getSize();
    const t = `PLOMI — ${m.reference} — dossier figé le ${fmt(new Date().toISOString())} — ${i + 1}/${total}`;
    pg.drawText(t, { x: width - 48 - font.widthOfTextAtSize(t, 7), y: 10, size: 7, font, color: GREY });
  });
  const bytes = await out.save();
  const path = `${base}/dossier.pdf`;
  const { error: eUp } = await db.storage.from("documents").upload(path, bytes, { contentType: "application/pdf", upsert: true });
  if (eUp) throw new Error("Upload impossible : " + eUp.message);
  if (tmpFiles.length) await db.storage.from("documents").remove(tmpFiles);
  return { path, pages: total, size: bytes.length, videos };
}

Deno.serve(async (req) => {
  let body: any = {};
  try { body = await req.json(); } catch { /* corps vide */ }
  const token = body?.token ?? "";
  if (!token) return json({ error: "Jeton manquant" }, 401);

  let items: { id: string; organization_id: string }[] = [];
  if (body.mandate_id) {
    const { data: ok } = await db.rpc("cron_token_ok", { p_token: token });
    if (ok !== true) return json({ error: "Jeton invalide" }, 401);
    items = [{ id: body.mandate_id, organization_id: "" }];
  } else {
    const { data, error } = await db.rpc("mandate_freeze_pending", { p_token: token, p_limit: 5 });
    if (error) return json({ error: error.message }, 401);
    items = data ?? [];
  }

  const results: unknown[] = [];
  for (const it of items) {
    try {
      const r = await freezeOne(token, it);
      await db.rpc("mandate_freeze_done", { p_token: token, p_mandate_id: it.id, p_path: r.path, p_error: null });
      results.push({ id: it.id, ok: true, ...r });
    } catch (e) {
      const msg = String((e as Error)?.message ?? e);
      await db.rpc("mandate_freeze_done", { p_token: token, p_mandate_id: it.id, p_path: null, p_error: msg });
      results.push({ id: it.id, ok: false, error: msg });
    }
  }
  return json({ processed: results.length, results });
});
