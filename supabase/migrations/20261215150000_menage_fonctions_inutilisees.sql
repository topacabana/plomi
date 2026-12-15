-- Ménage du 15/12/2026 : fonctions que plus rien n'appelle.
-- Vérifié avant suppression : aucune référence dans les autres fonctions, déclencheurs,
-- règles RLS, vues, valeurs par défaut, contraintes, tâches planifiées (cron),
-- Edge Functions du dépôt, ni dans les deux applications WeWeb (audit complet des
-- pages, éléments, popups, workflows et formules).
-- Pas de CASCADE : si un objet dépendait encore d'une de ces fonctions, la migration échouerait.

-- Remplacées par une version plus récente
drop function if exists public.expert_submit_report(uuid);                                -- remplacée par expert_send_report
drop function if exists public.geocode_save(text, text, uuid, numeric, numeric, text);    -- remplacée par geocode_save_place
drop function if exists public.get_rapport_preview_data(uuid);                            -- remplacée par l'Edge Function generate-report-pdf

-- Sans aucun usage
drop function if exists public.get_complete_schema();
drop function if exists public.get_experts_by_profile(text);
drop function if exists public.current_user_role();
drop function if exists public.geo_km(numeric, numeric, numeric, numeric);
drop function if exists public.mandate_closure_label(text, text);
drop function if exists public.delete_plo_strategy(uuid);

-- Fonction de déclencheur rattachée à aucun déclencheur
drop function if exists public.increment_redrop_count();
