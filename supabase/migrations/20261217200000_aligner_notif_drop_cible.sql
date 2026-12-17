-- Alignement dépôt / production (17/12/2026), révélé par le test pgTAP 38.
-- En production, trg_notify_experts_targeted_drop convertit explicitement le type de
-- notification ('new_assignment'::notification_type). La version du dépôt (migration du
-- 23/11/2026) ne le faisait pas : avec SELECT DISTINCT, le littéral reste du texte et
-- l'insertion échoue, donc un drop ciblé sur des listes échouait dans la base reconstruite.
-- Cette migration remet dans le dépôt la définition exacte de la production.
-- En production, elle ne change rien (même définition).
create or replace function public.trg_notify_experts_targeted_drop()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if new.status::text in ('dropped', 'redrop') and old.status is distinct from new.status
     and cardinality(coalesce(new.target_list_ids, '{}')) > 0 then
    insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
    select distinct e.user_id, new.id, 'new_assignment'::notification_type, 'Nouveau mandat disponible',
           'Le mandat ' || coalesce(new.reference, '') || coalesce(' (' || nullif(trim(concat_ws(' ', new.postal_code, new.city)), '') || ')', '')
             || ' est proposé à votre liste : il est sur votre carte.',
           'in_app'::notification_channel, false, now(), 'mandate', new.id, 'dashboard'::notification_target_type
      from public.expert_list_members lm
      join public.experts e on e.id = lm.expert_id
     where lm.list_id = any(new.target_list_ids)
       and e.user_id is not null and e.status_experts::text <> 'suspendu';
  end if;
  return new;
end $function$;

comment on function public.trg_notify_experts_targeted_drop() is 'Déclencheur : prévient les membres des listes ciblées qu''un mandat les attend sur la carte.';
