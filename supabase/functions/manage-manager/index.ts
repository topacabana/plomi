// PLOMI — manage-manager (superviseur uniquement)
// POST { action: "create", email, first_name, last_name, phone?, is_supervisor? } -> invitation par e-mail + profil gestionnaire
// POST { action: "update", id, first_name, last_name, phone?, is_supervisor? }    -> RPC supervisor_save_manager
// POST { action: "remove", id }                                                   -> RPC supervisor_remove_manager + blocage de la connexion
// POST { action: "remove_expert", id, motif? }                                    -> RPC supervisor_delete_expert + blocage de la connexion de l'expert
// Option soft_errors: true -> les refus répondent 200 { ok: false, error } (workflows natifs WeWeb)
// v6 (18/12/2026) : le lien d'invitation renvoie vers la page « Nouveau mot de passe » de l'app gestionnaire
//   (adresse publiée lue dans app_settings.manager_app_origin). Sans redirection explicite, Supabase renvoyait
//   vers l'adresse par défaut du projet, l'app expert, qui déconnecte aussitôt un compte gestionnaire.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Méthode non autorisée" }, 405);
  // soft_errors: true -> réponse 200 { ok: false, error } au lieu d'un statut 4xx/5xx,
  // pour que les workflows natifs WeWeb (Invoke Edge Function) puissent afficher le motif du refus.
  let soft = false;
  const out = (b: Record<string, unknown>, status = 200) =>
    soft && status >= 400 ? json({ ok: false, ...b }, 200) : json({ ok: status < 400, ...b }, status);
  try {
    const body = await req.json().catch(() => ({}));
    soft = body?.soft_errors === true;
    const url = Deno.env.get("SUPABASE_URL")!, anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const asUser = createClient(url, anon, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

    const { data: u } = await asUser.auth.getUser();
    const me = u?.user?.id;
    if (!me) return out({ error: "Utilisateur non connecté" }, 401);
    const { data: isSup } = await asUser.rpc("is_supervisor");
    if (!isSup) return out({ error: "Accès réservé au superviseur" }, 403);

    const first = String(body.first_name ?? "").trim(), last = String(body.last_name ?? "").trim();
    const phone = String(body.phone ?? "").trim() || null;
    const sup = !!body.is_supervisor;

    if (body.action === "create") {
      const email = String(body.email ?? "").trim().toLowerCase();
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return out({ error: "Adresse e-mail invalide" }, 400);
      if (!first || !last) return out({ error: "Le prénom et le nom sont obligatoires" }, 400);

      const { data: meProfile } = await admin.from("user_profiles").select("organization_id").eq("id", me).single();
      const { data: existing } = await admin.from("user_profiles").select("id, removed_at, organization_id, role").eq("email", email).maybeSingle();
      if (existing && existing.role === "expert") return out({ error: "Cette adresse est déjà utilisée par un compte expert" }, 409);
      // Un profil sans organisation (invitation précédente interrompue) peut être repris.
      if (existing && !existing.removed_at && existing.organization_id) return out({ error: "Un compte existe déjà avec cette adresse" }, 409);

      let id = existing?.id as string | undefined;
      if (id) {
        // Ancien gestionnaire retiré ou invitation interrompue : on le réactive
        await admin.auth.admin.updateUserById(id, { ban_duration: "none" });
      } else {
        const { data: origine } = await admin.from("app_settings").select("value").eq("key", "manager_app_origin").maybeSingle();
        const appGestionnaire = String(origine?.value ?? "").replace(/\/+$/, "");
        const { data: inv, error: eInv } = await admin.auth.admin.inviteUserByEmail(email, {
          data: { first_name: first, last_name: last, name: `${first} ${last}`, role: "gestionnaire_assurance" },
          ...(appGestionnaire ? { redirectTo: `${appGestionnaire}/nouveau-mot-de-passe` } : {}),
        });
        if (eInv) return out({ error: "Invitation impossible : " + eInv.message }, 400);
        id = inv.user!.id;
      }
      const { error: eUp } = await admin.from("user_profiles").upsert({
        id, email, first_name: first, last_name: last, phone, role: "gestionnaire_assurance",
        organization_id: meProfile?.organization_id, is_supervisor: sup, account_status: null, availability_status: null,
        removed_at: null, presence_status: "offline", updated_at: new Date().toISOString(),
      });
      if (eUp) return out({ error: eUp.message }, 400);
      await admin.from("activity_logs").insert({
        user_id: me, organization_id: meProfile?.organization_id, entity_type: "user", entity_id: id,
        action: "manager_created", new_values_json: { email, first_name: first, last_name: last, is_supervisor: sup },
      });
      return out({ id, message: existing?.removed_at ? `${first} ${last} est réintégré dans l'équipe.` : `Invitation envoyée à ${email}.` });
    }

    if (body.action === "update") {
      const { error } = await asUser.rpc("supervisor_save_manager", {
        p_id: body.id, p_first_name: first, p_last_name: last, p_phone: phone, p_is_supervisor: sup,
      });
      if (error) return out({ error: error.message }, 400);
      return out({ message: "Gestionnaire modifié" });
    }

    if (body.action === "remove") {
      const { error } = await asUser.rpc("supervisor_remove_manager", { p_id: body.id });
      if (error) return out({ error: error.message }, 400);
      await admin.auth.admin.updateUserById(body.id, { ban_duration: "876000h" });
      return out({ message: "Gestionnaire retiré de l'équipe" });
    }

    if (body.action === "remove_expert") {
      const { data: expertUser, error } = await asUser.rpc("supervisor_delete_expert", {
        p_expert_id: body.id, p_motif: String(body.motif ?? "").trim() || null,
      });
      if (error) return out({ error: error.message }, 400);
      if (expertUser) await admin.auth.admin.updateUserById(expertUser as string, { ban_duration: "876000h" });
      return out({ message: "Expert supprimé" });
    }

    return out({ error: "Action inconnue" }, 400);
  } catch (e) {
    return out({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
