-- Rappel RDV expert : toutes les heures, notifie l'expert attribué
-- lorsque son RDV (créneau retenu) tombe dans les 3 prochaines heures.
-- Un seul rappel par mandat et par créneau (si le créneau change, nouveau rappel).

create or replace function public.send_expert_rdv_reminders()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_count integer := 0;
begin
  with due as (
    select m.id, m.reference, m.selected_slot_at, m.postal_code, m.city, e.user_id
      from public.mandates m
      join public.experts e on e.id = m.assigned_expert_id
     where m.status in ('assigned', 'planning')
       and m.selected_slot_at > now()
       and m.selected_slot_at <= now() + interval '3 hours'
       and e.user_id is not null
       and not exists (
         select 1 from public.notifications n
          where n.mandate_id = m.id
            and n.user_id = e.user_id
            and n.title = 'Rappel RDV'
            and n.created_at >= m.selected_slot_at - interval '4 hours'
       )
  ), ins as (
    insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
    select d.user_id, d.id, 'system', 'Rappel RDV',
           'RDV ' || coalesce(d.reference, '') || ' à '
             || to_char(d.selected_slot_at at time zone 'Europe/Paris', 'HH24"h"MI')
             || coalesce(' (' || nullif(trim(concat_ws(' ', d.postal_code, d.city)), '') || ')', '')
             || '. Pensez à votre code d''identification.',
           'in_app', false, now(), 'mandate', d.id, 'mandate'
      from due d
    returning 1
  )
  select count(*) into v_count from ins;
  return v_count;
end $$;

revoke all on function public.send_expert_rdv_reminders() from public, anon, authenticated;

select cron.unschedule('expert_rdv_reminder') where exists (select 1 from cron.job where jobname = 'expert_rdv_reminder');
select cron.schedule('expert_rdv_reminder', '3 * * * *', $c$ select public.send_expert_rdv_reminders() $c$);
