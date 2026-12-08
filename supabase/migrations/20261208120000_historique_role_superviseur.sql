-- Historique du mandat : le rôle de l'auteur reflète enfin le vrai profil.
-- Avant : tout utilisateur ayant une ligne user_profiles (experts compris) était affiché « Gestionnaire ».
-- Après : Expert (role = expert), Superviseur (is_supervisor), sinon Gestionnaire.
-- Patch ciblé de la définition actuelle de la vue ; mêmes options (aucune), rien d'autre ne change.
do $do$
declare
  d text := pg_get_viewdef('public.mandate_history'::regclass);
  a text := 'WHEN (up.id IS NOT NULL) THEN ''Gestionnaire''::text';
  b text := 'WHEN ((up.id IS NOT NULL) AND ((up.role)::text = ''expert''::text)) THEN ''Expert''::text'
            || E'\n            ' || 'WHEN ((up.id IS NOT NULL) AND COALESCE(up.is_supervisor, false)) THEN ''Superviseur''::text'
            || E'\n            ' || 'WHEN (up.id IS NOT NULL) THEN ''Gestionnaire''::text';
begin
  if position(a in d) = 0 then
    raise exception 'mandate_history : motif du rôle introuvable, patch non appliqué';
  end if;
  execute 'create or replace view public.mandate_history as ' || replace(d, a, b);
end $do$;
