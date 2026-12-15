-- Purge des brouillons (15/12/2026).
-- Un brouillon inchangé depuis 15 jours est supprimé : pour garder un mandat en attente
-- (confirmation client, RDV à caler…), on le crée puis on le suspend.
-- À J-3 (12 jours sans modification), le gestionnaire qui l'a créé reçoit une notification.
-- La suppression d'un mandat supprime en cascade ses verrous, notifications, documents, mails en attente…
-- Le bénéficiaire resté sans mandat est effacé par retention_sweep (orphelin depuis plus de 30 jours).

create or replace function public.purge_old_drafts(p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_warned  int := 0;
  v_deleted int := 0;
begin
  if p_dry_run then
    -- Simulation : on compte seulement
    select count(*) into v_warned
      from mandates m
     where m.status = 'draft'
       and m.updated_at <  now() - interval '12 days'
       and m.updated_at >= now() - interval '15 days'
       and not exists (select 1 from notifications n
                        where n.mandate_id = m.id and n.entity_type = 'mandate_draft_purge'
                          and n.created_at > m.updated_at);
    select count(*) into v_deleted
      from mandates where status = 'draft' and updated_at < now() - interval '15 days';
    return jsonb_build_object('dry_run', true, 'warned', v_warned, 'deleted', v_deleted);
  end if;

  -- 1) Avertissement à J-3, une seule fois depuis la dernière modification du brouillon
  insert into notifications (user_id, mandate_id, type, title, body, channel, entity_type, entity_id, target_type)
  select m.created_by_user_id, m.id, 'system'::notification_type,
         'Brouillon bientôt supprimé',
         'Le brouillon ' || coalesce(m.reference, '') || ' sera supprimé le '
           || to_char((m.updated_at + interval '15 days') at time zone 'Europe/Paris', 'DD/MM/YYYY')
           || ' s''il n''est pas modifié d''ici là. Complétez-le, ou créez le mandat et suspendez-le pour le garder en attente.',
         'in_app'::notification_channel, 'mandate_draft_purge', m.id, 'mandate'::notification_target_type
    from mandates m
   where m.status = 'draft'
     and m.created_by_user_id is not null
     and m.updated_at <  now() - interval '12 days'
     and m.updated_at >= now() - interval '15 days'
     and not exists (select 1 from notifications n
                      where n.mandate_id = m.id and n.entity_type = 'mandate_draft_purge'
                        and n.created_at > m.updated_at);
  get diagnostics v_warned = row_count;

  -- 2) Suppression des brouillons inchangés depuis 15 jours, puis avis au créateur
  --    (sans mandate_id : la notification survit à la suppression du mandat)
  with supprimes as (
    delete from mandates
     where status = 'draft' and updated_at < now() - interval '15 days'
    returning reference, created_by_user_id
  ), avis as (
    insert into notifications (user_id, type, title, body, channel, entity_type, target_type)
    select s.created_by_user_id, 'system'::notification_type,
           'Brouillon supprimé',
           'Le brouillon ' || coalesce(s.reference, '') || ' a été supprimé : il n''avait pas été modifié depuis 15 jours.',
           'in_app'::notification_channel, 'mandate_draft_purged', 'dashboard'::notification_target_type
      from supprimes s
     where s.created_by_user_id is not null
    returning 1
  )
  select count(*) into v_deleted from supprimes;

  return jsonb_build_object('dry_run', false, 'warned', v_warned, 'deleted', v_deleted);
end;
$$;

comment on function public.purge_old_drafts(boolean) is
  'Brouillons : notification au créateur à 12 jours sans modification, suppression à 15 jours. Appelée chaque nuit par pg_cron (purge_old_drafts).';

-- Réservée à la tâche planifiée
revoke execute on function public.purge_old_drafts(boolean) from public, anon, authenticated;

-- Chaque nuit à 3 h 13
select cron.unschedule(jobid) from cron.job where jobname = 'purge_old_drafts';
select cron.schedule('purge_old_drafts', '13 3 * * *', 'select public.purge_old_drafts(false)');
