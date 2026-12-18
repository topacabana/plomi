// PLOMI — invite-expert : le superviseur crée un expert.
// 1. vérifie que l'appelant est gestionnaire superviseur ; 2. envoie l'invitation e-mail (compte Auth) ;
// 3. crée la fiche via create_expert_record (règles en base) ; annule le compte si la fiche est refusée.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const user = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

    const { data: { user: me } } = await user.auth.getUser();
    if (!me) return json({ error: "Non connecté" }, 401);
    const { data: isManager } = await user.rpc("is_manager");
    if (!isManager) return json({ error: "Réservé aux gestionnaires" }, 403);
    const { data: isSupervisor } = await user.rpc("is_supervisor");
    if (!isSupervisor) return json({ error: "Réservé au superviseur" }, 403);

    const body = await req.json();
    const data = body?.data ?? body ?? {};

    // Mode modification (Détails_expert → Expert_création/{id}) : met à jour la fiche d'un expert
    // de la base de l'organisation du superviseur. L'e-mail (compte de connexion) n'est pas modifié.
    if (body?.expert_id) {
      const id = String(body.expert_id);
      const { data: me2 } = await admin.from("user_profiles").select("organization_id").eq("id", me.id).maybeSingle();
      const { data: link } = await admin.from("org_experts").select("expert_id")
        .eq("organization_id", me2?.organization_id ?? "").eq("expert_id", id).maybeSingle();
      if (!link) return json({ error: "Cet expert n'est pas dans votre base" }, 403);
      const t = (k: string) => { const v = String(data[k] ?? "").trim(); return v || null; };
      if (!t("first_name") || !t("last_name")) return json({ error: "Le prénom et le nom sont obligatoires" }, 400);
      if (!t("company_name")) return json({ error: "La société est obligatoire" }, 400);
      const upd: Record<string, unknown> = {
        first_name: t("first_name"), last_name: t("last_name"), phone: t("phone"),
        company_name: t("company_name"), siret: t("siret"), address_line_1: t("address_line_1"),
        postal_code: t("postal_code"), city: t("city"), coverage_zone: t("coverage_zone"), updated_at: new Date().toISOString(),
      };
      // Conventions : remplacées dès qu'une liste est transmise (cases à cocher : une liste vide = aucune)
      if (Array.isArray(data.agreements)) upd.agreements = data.agreements.map((x: unknown) => String(x).toLowerCase());
      const { data: ex, error: upErr } = await admin.from("experts").update(upd).eq("id", id).select("user_id").maybeSingle();
      if (upErr || !ex) return json({ error: upErr?.message ?? "Expert introuvable" }, 400);
      if (ex.user_id) {
        await admin.from("user_profiles").update({ first_name: upd.first_name, last_name: upd.last_name, phone: upd.phone }).eq("id", ex.user_id);
      }
      await admin.from("activity_logs").insert({
        user_id: me.id, entity_type: "user", entity_id: id, action: "expert_updated",
        new_values_json: { fields: Object.keys(upd).filter((k) => k !== "updated_at") },
      });
      return json({ expert_id: id, updated: true });
    }

    const email = String(data.email ?? "").trim().toLowerCase();
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json({ error: "E-mail invalide" }, 400);

    const { data: existing } = await admin.from("user_profiles").select("id").eq("email", email).maybeSingle();
    if (existing) return json({ error: "Un compte existe déjà avec cet e-mail" }, 409);

    const { data: inv, error: invErr } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { role: "expert", first_name: data.first_name ?? "", last_name: data.last_name ?? "" },
      ...(body?.redirect_to ? { redirectTo: body.redirect_to } : {}),
    });
    if (invErr || !inv?.user) return json({ error: invErr?.message ?? "Invitation impossible" }, 400);

    const { data: expertId, error: recErr } = await admin.rpc("create_expert_record", {
      p_manager_id: me.id, p_user_id: inv.user.id, p_data: { ...data, email },
    });
    if (recErr) {
      await admin.auth.admin.deleteUser(inv.user.id);
      return json({ error: recErr.message }, 400);
    }
    return json({ expert_id: expertId, user_id: inv.user.id, invited: email });
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
