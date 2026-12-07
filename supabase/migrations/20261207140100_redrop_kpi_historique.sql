-- Redrop : corrections après tests (07/12/2026)
-- 1. La clôture d'un mandat dont le rapport est refusé ne compte plus « rapport validé » dans les stats de l'expert.
-- 2. Libellés d'historique : « Clôturé · rapport refusé (redrop) » et « Rapport refusé : redrop créé ».
-- 3. La ligne d'historique de clôture du mandat d'origine porte closure_type = redropped.
do $do$
declare d text;
begin
  d := replace(pg_get_functiondef('public.trg_kpi_on_mandate_closed'::regproc),
    $x$if new.status = 'closed' and coalesce(new.closure_type, 'completed') = 'completed' then$x$,
    $x$if new.status = 'closed' and coalesce(new.closure_type, 'completed') = 'completed'
       and not exists (select 1 from public.rdf_reports rr where rr.mandate_id = new.id and rr.rejected_at is not null) then$x$);
  execute d;
  d := replace(pg_get_functiondef('public.activity_label(text, jsonb, jsonb)'::regprocedure),
    $x$when 'closed' then case when p_new->>'closure_type' = 'without_follow_up' then 'Clôture sans suite' else 'Clôturé' end$x$,
    $x$when 'closed' then case when p_new->>'closure_type' = 'without_follow_up' then 'Clôture sans suite'
                                   when p_new->>'closure_type' = 'redropped' then 'Clôturé · rapport refusé (redrop)' else 'Clôturé' end$x$);
  d := replace(d,
    $x$when 'report_validated' then 'Rapport validé'$x$,
    $x$when 'report_validated' then 'Rapport validé'
    when 'redrop_created' then 'Rapport refusé : redrop créé'$x$);
  execute d;
  d := replace(pg_get_functiondef('public.manager_redrop_mandate(uuid, text, text, uuid[], uuid, jsonb, boolean)'::regprocedure),
    $x$    update public.mandates set closure_type = 'redropped' where id = v_src.id;$x$,
    $x$    update public.mandates set closure_type = 'redropped' where id = v_src.id;
    update public.activity_logs set new_values_json = new_values_json || '{"closure_type":"redropped"}'::jsonb
     where entity_id = v_src.id and action = 'status_transition' and created_at >= now() and new_values_json->>'status' = 'closed';$x$);
  execute d;
end $do$;

-- 4. Lancement automatique : plus de notification « redrop lancé » (doublon de « redroppé »).
create or replace function public.trg_redrop_autolaunch()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  -- succès : la notification « redroppé » existante suffit ; échec : redrop_launch prévient les gestionnaires
  perform public.redrop_launch(new.id);
  return null;
end $$;

-- 5. Garde : passage en « redrop » réservé aux mandats -R (créés par manager_redrop_mandate).
do $do$
declare d text;
begin
  d := replace(pg_get_functiondef('public.transition_mandate_status'::regproc),
    $x$    if not (p_new_status = any(v_allowed)) then$x$,
    $x$    if p_new_status = 'redrop' and not exists (select 1 from public.mandates
         where id = p_mandate_id and parent_mandate_id is not null and coalesce(redrop_count, 0) > 0) then
        raise exception 'Le redrop se fait depuis la fiche d''un mandat en attente de rapport (bouton « Redrop » : rapport refusé)';
    end if;
    if not (p_new_status = any(v_allowed)) then$x$);
  execute d;
end $do$;
