-- Validation de la présence par le gestionnaire (secours en cas d'indisponibilité de l'envoi d'e-mails)
-- Le gestionnaire appelle le bénéficiaire, fait confirmer l'identité de l'expert présent, puis valide avec un motif.

alter table public.presence_verifications
  add column if not exists verified_by uuid references auth.users(id) on delete set null,
  add column if not exists reason text;

alter table public.presence_verifications drop constraint if exists presence_verifications_method_check;
alter table public.presence_verifications add constraint presence_verifications_method_check
  check (method = any (array['email_code', 'decharge', 'gestionnaire']));
alter table public.mandates drop constraint if exists mandates_presence_method_chk;
alter table public.mandates add constraint mandates_presence_method_chk
  check (presence_method is null or presence_method = any (array['email_code', 'decharge', 'gestionnaire']));

create index if not exists presence_verifications_verified_by_fk_idx on public.presence_verifications (verified_by);

create or replace function public.manager_validate_presence(p_mandate_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_org uuid := public.current_user_organization_id();
  v_m public.mandates%rowtype;
  v_user uuid;
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
begin
  if not public.is_manager() then return jsonb_build_object('ok', false, 'error', 'Réservé aux gestionnaires.'); end if;
  if v_reason is null or length(v_reason) < 10 then
    return jsonb_build_object('ok', false, 'error', 'Indiquez le motif (10 caractères minimum) : comment la présence a été confirmée.');
  end if;
  select * into v_m from public.mandates where id = p_mandate_id and insurance_org_id = v_org for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'Mandat introuvable dans votre organisation.'); end if;
  if v_m.status::text <> 'assigned' or v_m.assigned_expert_id is null then
    return jsonb_build_object('ok', false, 'error', 'Seul un mandat attribué et pas encore démarré peut être débloqué.');
  end if;
  if v_m.presence_verified_at is not null then
    return jsonb_build_object('ok', true, 'already', true, 'method', v_m.presence_method);
  end if;

  insert into public.presence_verifications (mandate_id, expert_id, method, verified_at, verified_by, reason, code_hash, locked_at)
  values (p_mandate_id, v_m.assigned_expert_id, 'gestionnaire', now(), auth.uid(), left(v_reason, 500), null, null)
  on conflict (mandate_id, expert_id) do update
     set method = 'gestionnaire', verified_at = now(), verified_by = auth.uid(), reason = left(v_reason, 500),
         code_hash = null, locked_at = null;
  update public.mandates
     set presence_verified_at = now(), presence_method = 'gestionnaire', arrived_at = coalesce(arrived_at, now())
   where id = p_mandate_id;

  insert into public.activity_logs (user_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), 'mandate', p_mandate_id, 'presence_validated_by_manager',
          jsonb_build_object('expert_id', v_m.assigned_expert_id, 'reason', left(v_reason, 500)));
  insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
  values (v_m.assigned_expert_id, 'presence_verified', p_mandate_id,
          jsonb_build_object('method', 'gestionnaire', 'planned_at', coalesce(v_m.selected_slot_at, v_m.slot_1_at)));

  select e.user_id into v_user from public.experts e where e.id = v_m.assigned_expert_id;
  if v_user is not null then
    insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
    values (v_user, p_mandate_id, 'system', v_m.reference || ' : présence validée par le gestionnaire',
            'Votre gestionnaire a confirmé votre présence auprès du bénéficiaire. Vous pouvez commencer l''expertise.',
            'in_app', false, now(), 'mandate', p_mandate_id, 'mandate');
  end if;
  perform public.notify_managers(v_m.insurance_org_id, 'system', v_m.reference || ' : présence validée par un gestionnaire',
    'Motif : ' || left(v_reason, 300), p_mandate_id, 'mandate', p_mandate_id, 'mandate_details', auth.uid());
  return jsonb_build_object('ok', true, 'method', 'gestionnaire');
exception when others then
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end
$function$;

revoke all on function public.manager_validate_presence(uuid, text) from public, anon;
grant execute on function public.manager_validate_presence(uuid, text) to authenticated;

-- Libellé dans l'historique du mandat
do $$
declare d text;
begin
  select pg_get_functiondef('public.activity_label(text,jsonb,jsonb)'::regprocedure) into d;
  if position('presence_validated_by_manager' in d) = 0 then
    d := replace(d, 'when ''expert_deleted''',
      'when ''presence_validated_by_manager'' then ''Présence validée par le gestionnaire''
    when ''expert_deleted''');
    execute d;
  end if;
end $$;
