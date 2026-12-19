-- 19/12/2026 : faille d'élévation de privilèges (claude/faille-elevation-privileges-2026-12-19.md).
--
-- La RLS choisit les LIGNES qu'un utilisateur peut modifier, pas les COLONNES. Avec le droit UPDATE
-- sur toute la table, un utilisateur connecté pouvait modifier, par l'API REST, sa propre ligne de
-- user_profiles (role, is_supervisor, organization_id, removed_at), sa fiche experts (suspension,
-- note, CGU), ses affectations (mandate_id, status), ses interventions et ses notifications.
--
-- Contrôles faits avant d'écrire cette migration :
--   - aucune fonction SECURITY INVOKER (ni déclencheur) n'écrit dans ces cinq tables ;
--   - les deux apps WeWeb écrivent par des fonctions Postgres (SECURITY DEFINER) ou des Edge Functions ;
--   - les Edge Functions écrivent avec la clé de service ;
--   - journaux de l'API sur 7 jours : aucune écriture directe venant des navigateurs.
-- Le retrait des droits ne touche donc ni les fonctions SECURITY DEFINER, ni la clé de service.
-- La lecture (SELECT, filtrée par la RLS) est conservée. Les règles RLS d'écriture restent en place
-- mais deviennent inactives : elles serviraient de seconde barrière si un droit était rouvert.

revoke insert, update, delete, truncate on public.user_profiles       from anon, authenticated;
revoke insert, update, delete, truncate on public.experts             from anon, authenticated;
revoke insert, update, delete, truncate on public.mandate_assignments from anon, authenticated;
revoke insert, update, delete, truncate on public.interventions       from anon, authenticated;
revoke insert, update, delete, truncate on public.notifications       from anon, authenticated;

-- Les droits par colonne éventuels sont retirés aussi (un REVOKE de table ne les enlève pas).
do $$
declare r record;
begin
  for r in
    select c.table_name, c.column_name, c.grantee, c.privilege_type
      from information_schema.column_privileges c
     where c.table_schema = 'public'
       and c.table_name in ('user_profiles', 'experts', 'mandate_assignments', 'interventions', 'notifications')
       and c.grantee in ('anon', 'authenticated')
       and c.privilege_type in ('INSERT', 'UPDATE')
  loop
    execute format('revoke %s (%I) on public.%I from %I', r.privilege_type, r.column_name, r.table_name, r.grantee);
  end loop;
end $$;
