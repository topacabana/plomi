-- REDROP = rapport reçu mais refusé par le gestionnaire (décision Thomas, 07/12/2026)
--  * seulement depuis « en attente de rapport », rapport reçu, motif obligatoire, gestionnaire uniquement ;
--  * le rapport d'origine est marqué refusé (compte dans la fiabilité), l'expert est notifié et suspendu ;
--  * le mandat d'origine est clôturé (closure_type = 'redropped') ;
--  * un NOUVEAU mandat MAN-xxxx-R (puis -R2, -R3…) relié à l'original, priorité critique,
--    lancé sur une ou plusieurs listes OU attribué directement à un expert ;
--  * créneaux : 3 nouveaux créneaux saisis par le gestionnaire, OU lien « choisissez vos créneaux »
--    envoyé au bénéficiaire ; dans ce cas le redrop part tout seul dès que les créneaux sont connus ;
--  * e-mail au bénéficiaire « un second passage d'expert est nécessaire ».
-- Une simple re-diffusion (après abandon, suspension…) n'est plus convertie en « redrop »,
-- sauf pour un mandat qui est lui-même un redrop.

-- 1. Colonnes et contraintes ------------------------------------------------------------
alter table public.mandates add column if not exists redrop_target jsonb;
comment on column public.mandates.redrop_target is
  'Redrop en attente des créneaux du bénéficiaire : {mode: drop|assign, list_ids, expert_id}. Vidé au lancement.';

alter table public.mandates drop constraint if exists mandates_closure_type_check;
alter table public.mandates add constraint mandates_closure_type_check
  check (closure_type = any (array['completed', 'without_follow_up', 'redropped']));

create or replace function public.mandate_closure_label(p_status text, p_closure_type text)
returns text language sql immutable set search_path to 'public' as $$
  select case when p_status = 'closed' and p_closure_type = 'without_follow_up' then 'Clôturé sans suite'
              when p_status = 'closed' and p_closure_type = 'redropped' then 'Clôturé · rapport refusé (redrop)'
              else public.mandate_status_label(p_status) end $$;

alter table public.beneficiary_email_outbox drop constraint if exists beneficiary_email_outbox_kind_check;
alter table public.beneficiary_email_outbox add constraint beneficiary_email_outbox_kind_check
  check (kind in ('welcome', 'assigned', 'completion', 'redrop'));

-- Le compteur est posé à la création du mandat -R : plus de +1 automatique (il doublait).
drop trigger if exists trg_increment_redrop_count on public.mandates;

-- 2. Transitions : plus de conversion automatique en redrop, plus de redrop d'un mandat en cours ----
do $do$
declare d text;
begin
  d := pg_get_functiondef('public.transition_mandate_status'::regproc);
  d := replace(d,
    $x$and exists (select 1 from public.mandates where id = p_mandate_id and drop_at is not null) then$x$,
    $x$and exists (select 1 from public.mandates where id = p_mandate_id and parent_mandate_id is not null and coalesce(redrop_count, 0) > 0) then$x$);
  d := replace(d,
    $x$when 'assigned'       then array['in_progress','drop_pending','redrop','suspended','cancelled','closed']::mandate_status[]$x$,
    $x$when 'assigned'       then array['in_progress','drop_pending','suspended','cancelled','closed']::mandate_status[]$x$);
  d := replace(d,
    $x$when 'in_progress'    then array['waiting_report','redrop','drop_pending','suspended','closed']::mandate_status[]$x$,
    $x$when 'in_progress'    then array['waiting_report','drop_pending','suspended','closed']::mandate_status[]$x$);
  d := replace(d,
    $x$when 'waiting_report' then array['closed','redrop','assigned']::mandate_status[]$x$,
    $x$when 'waiting_report' then array['closed','assigned']::mandate_status[]$x$);
  execute d;
end $do$;

-- 3. Lancement d'un mandat -R (listes ou expert) ---------------------------------------------
create or replace function public.redrop_launch(p_mandate_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_m public.mandates%rowtype; v_t jsonb; v_e uuid; v_list uuid[]; v_err text;
begin
  select * into v_m from public.mandates where id = p_mandate_id for update;
  v_t := v_m.redrop_target;
  if v_t is null then return jsonb_build_object('ok', false, 'error', 'Aucun redrop en attente'); end if;
  update public.mandates set redrop_target = null, priority = 'critical' where id = p_mandate_id;
  if v_m.status in ('draft', 'new') then
    perform public.transition_mandate_status(p_mandate_id, 'drop_pending');
  end if;

  begin
    if v_t->>'mode' = 'assign' then
      v_e := (v_t->>'expert_id')::uuid;
      if not exists (select 1 from public.org_experts oe where oe.expert_id = v_e and oe.organization_id = v_m.insurance_org_id) then
        raise exception 'expert absent de la base';
      end if;
      if exists (select 1 from public.experts e where e.id = v_e and e.status_experts::text = 'suspendu') then
        raise exception 'expert suspendu entre-temps';
      end if;
      perform public.transition_mandate_status(p_mandate_id, 'assigned', v_e, null, 'manual');
    else
      select array_agg(x::uuid) into v_list from jsonb_array_elements_text(coalesce(v_t->'list_ids', '[]'::jsonb)) x;
      perform public.transition_mandate_status(p_mandate_id, 'redrop', null, null, 'manual', v_list);
    end if;
  exception when others then
    v_err := sqlerrm;
    perform public.notify_managers(v_m.insurance_org_id, 'system', v_m.reference || ' : redrop à relancer',
      'Le redrop n''a pas pu partir automatiquement (' || v_err || '). Relancez-le depuis la Liste de drop.',
      v_m.id, 'mandate', v_m.id, 'drop_pending', null);
    return jsonb_build_object('ok', false, 'error', v_err);
  end;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.redrop_launch(uuid) from public, anon, authenticated;

-- Dès que les créneaux sont connus (formulaire client ou saisie après rappel), le redrop part.
create or replace function public.trg_redrop_autolaunch()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if coalesce((public.redrop_launch(new.id)->>'ok')::boolean, false) then
    perform public.notify_managers(new.insurance_org_id, 'system', new.reference || ' : redrop lancé',
      'Les créneaux sont connus : le redrop est parti automatiquement.', new.id, 'mandate', new.id, 'mandate_details', null);
  end if;
  return null;
end $$;
drop trigger if exists redrop_autolaunch on public.mandates;
create trigger redrop_autolaunch
  after update on public.mandates
  for each row
  when (new.completion_status = 'complete' and old.completion_status is distinct from 'complete' and new.redrop_target is not null)
  execute function public.trg_redrop_autolaunch();

-- 4. Redrop par le gestionnaire --------------------------------------------------------------
drop function if exists public.manager_redrop_mandate(uuid, text);
create or replace function public.manager_redrop_mandate(
  p_mandate_id uuid,
  p_motif text default null,
  p_mode text default 'drop',          -- 'drop' (listes) ou 'assign' (expert)
  p_list_ids uuid[] default null,
  p_expert_id uuid default null,
  p_slots jsonb default null,          -- 3 dates ISO
  p_send_link boolean default false)   -- true : lien « choisissez vos créneaux » au bénéficiaire
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare
  v_org uuid := public.current_user_organization_id();
  v_src public.mandates%rowtype;
  v_motif text := nullif(btrim(coalesce(p_motif, '')), '');
  v_link boolean := coalesce(p_send_link, false);
  v_s timestamptz[]; v_x timestamptz; v_h int;
  v_base text; v_ref text; v_n int := 1;
  v_row jsonb; v_new uuid; v_user uuid; v_email text; v_token text; v_res jsonb;
begin
  if not public.is_manager() then return jsonb_build_object('ok', false, 'error', 'Réservé aux gestionnaires.'); end if;
  select * into v_src from public.mandates where id = p_mandate_id and insurance_org_id = v_org for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'Mandat introuvable dans votre organisation.'); end if;
  if v_motif is null then return jsonb_build_object('ok', false, 'error', 'Saisissez la justification du redrop.'); end if;
  if v_src.status <> 'waiting_report' then
    return jsonb_build_object('ok', false, 'error', 'Le redrop se fait uniquement sur un mandat en attente de rapport (rapport reçu, pas encore validé).');
  end if;
  if not exists (select 1 from public.rdf_reports r where r.mandate_id = p_mandate_id and r.status in ('submitted', 'completed', 'validated') and r.rejected_at is null)
     and not exists (select 1 from public.investigation_reports i where i.mandate_id = p_mandate_id and i.status::text in ('transmis', 'en_attente', 'accepter')) then
    return jsonb_build_object('ok', false, 'error', 'Aucun rapport reçu pour ce mandat.');
  end if;

  -- Cible
  if p_mode not in ('drop', 'assign') then return jsonb_build_object('ok', false, 'error', 'Choisissez « Listes » ou « Expert ».'); end if;
  if p_mode = 'drop' then
    if cardinality(coalesce(p_list_ids, '{}')) = 0 then
      return jsonb_build_object('ok', false, 'error', 'Choisissez au moins une liste d''experts.');
    end if;
    if exists (select 1 from unnest(p_list_ids) x
                where not exists (select 1 from public.expert_lists l where l.id = x and l.organization_id = v_org and l.is_active)) then
      return jsonb_build_object('ok', false, 'error', 'Liste introuvable dans votre organisation.');
    end if;
  else
    if p_expert_id is null then return jsonb_build_object('ok', false, 'error', 'Choisissez l''expert.'); end if;
    if p_expert_id = v_src.assigned_expert_id then
      return jsonb_build_object('ok', false, 'error', 'Choisissez un autre expert que celui dont le rapport est refusé.');
    end if;
    if not exists (select 1 from public.org_experts oe where oe.expert_id = p_expert_id and oe.organization_id = v_org) then
      return jsonb_build_object('ok', false, 'error', 'Recrutez d''abord l''expert dans votre base.');
    end if;
    if exists (select 1 from public.experts e where e.id = p_expert_id and e.status_experts::text = 'suspendu') then
      return jsonb_build_object('ok', false, 'error', 'Cet expert est suspendu.');
    end if;
  end if;

  -- Créneaux ou lien
  select b.email into v_email from public.beneficiaries b where b.id = v_src.beneficiary_id;
  if v_link then
    if v_email is null or btrim(v_email) = '' then
      return jsonb_build_object('ok', false, 'error', 'Le bénéficiaire n''a pas d''e-mail : saisissez les 3 créneaux.');
    end if;
  else
    begin
      select array_agg(x::timestamptz order by x::timestamptz) into v_s
        from jsonb_array_elements_text(coalesce(p_slots, '[]'::jsonb)) x where btrim(x) <> '';
    exception when others then return jsonb_build_object('ok', false, 'error', 'Créneaux illisibles.');
    end;
    if coalesce(cardinality(v_s), 0) <> 3 then
      return jsonb_build_object('ok', false, 'error', 'Saisissez 3 créneaux, ou envoyez le lien au bénéficiaire.');
    end if;
    if (select count(distinct date_trunc('hour', s)) from unnest(v_s) s) < 3 then
      return jsonb_build_object('ok', false, 'error', 'Les 3 créneaux doivent être différents.');
    end if;
    foreach v_x in array v_s loop
      if v_x < now() + interval '12 hours' then return jsonb_build_object('ok', false, 'error', 'Chaque créneau doit être au moins 12 heures à l''avance.'); end if;
      if v_x > now() + interval '3 months' then return jsonb_build_object('ok', false, 'error', 'Les créneaux doivent être dans les 3 prochains mois.'); end if;
      v_h := extract(hour from v_x at time zone 'Europe/Paris');
      if v_h < 7 or v_h >= 20 then return jsonb_build_object('ok', false, 'error', 'Les créneaux doivent être entre 7 h et 20 h.'); end if;
    end loop;
  end if;

  begin
    -- Référence MAN-xxxx-R, -R2, -R3…
    v_base := regexp_replace(v_src.reference, '-R\d*$', '');
    v_ref := v_base || '-R';
    while exists (select 1 from public.mandates where reference = v_ref) loop
      v_n := v_n + 1; v_ref := v_base || '-R' || v_n;
    end loop;

    -- Nouveau mandat : copie du dossier
    v_row := to_jsonb(v_src)
      - array['id','reference','status','workflow_stage','visible_on_map','drop_at','expiry_at','assigned_at','closed_at',
              'closure_type','redrop_count','assigned_expert_id','expert_first_name','expert_last_name','started_at','dropped_by',
              'slot_1_at','slot_2_at','slot_3_at','selected_slot_at','target_list_ids','motif_abandon','date_abandon',
              'arrived_at','travel_time_min','travel_distance_km','travel_expert_id','travel_computed_at','travel_error',
              'presence_verified_at','presence_method','scheduled_date','scheduled_time_slot','scheduled_date_2','scheduled_date_3',
              'created_at','updated_at','created_by_user_id','parent_mandate_id','redrop_target','import_id',
              'completion_status','completion_requested_at','completion_answered_at','callback_phone','callback_slot','callback_note',
              'frozen_pdf_path','frozen_pdf_at','frozen_pdf_attempts','frozen_pdf_error'];
    v_row := v_row || jsonb_build_object(
      'id', gen_random_uuid(), 'created_at', now(), 'updated_at', now(), 'visible_on_map', false,
      'reference', v_ref, 'status', 'draft', 'workflow_stage', 'pending', 'parent_mandate_id', v_src.id,
      'created_by_user_id', auth.uid(), 'redrop_count', coalesce(v_src.redrop_count, 0) + 1, 'priority', 'critical',
      'target_list_ids', '{}'::uuid[], 'frozen_pdf_attempts', 0,
      'slot_1_at', v_s[1], 'slot_2_at', v_s[2], 'slot_3_at', v_s[3],
      'completion_status', case when v_link then 'awaiting_client' else 'complete' end,
      'completion_requested_at', case when v_link then now() end,
      'redrop_target', jsonb_build_object('mode', p_mode, 'list_ids', to_jsonb(coalesce(p_list_ids, '{}')), 'expert_id', p_expert_id),
      'description', concat_ws(E'\n', 'Redrop du mandat ' || v_src.reference || ' (rapport refusé : ' || v_motif || ').', v_src.description));
    insert into public.mandates select * from jsonb_populate_record(null::public.mandates, v_row) returning id into v_new;

    -- Mandat d'origine : rapport refusé, expert notifié + suspendu, mandat clôturé
    update public.rdf_reports set rejected_at = now(), rejection_reason = v_motif
     where mandate_id = v_src.id and rejected_at is null and status <> 'draft';
    update public.investigation_reports set status = 'refuser'
     where mandate_id = v_src.id and status::text in ('transmis', 'en_attente', 'accepter');
    if v_src.assigned_expert_id is not null then
      insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
      values (v_src.assigned_expert_id, 'report_rejected', v_src.id, jsonb_build_object('motif', v_motif, 'redrop_reference', v_ref)),
             (v_src.assigned_expert_id, 'redrop_caused', v_src.id, jsonb_build_object('reason', 'report_rejected', 'redrop_reference', v_ref));
      select user_id into v_user from public.experts where id = v_src.assigned_expert_id;
      if v_user is not null then
        insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
        values (v_user, v_src.id, 'status_change', 'Rapport refusé',
                'Votre rapport ' || coalesce(v_src.reference, '') || ' a été refusé : ' || v_motif
                  || '. Votre compte est suspendu : contactez votre gestionnaire.',
                'in_app', false, now(), 'mandate', v_src.id, 'dashboard');
      end if;
    end if;
    perform public.transition_mandate_status(v_src.id, 'closed', null, 'Rapport refusé : redrop en ' || v_ref || ' (' || v_motif || ')', null, null);
    update public.mandates set closure_type = 'redropped' where id = v_src.id;
    if v_src.assigned_expert_id is not null then
      perform public.expert_suspend_internal(v_src.assigned_expert_id,
        'Rapport refusé (mandat ' || coalesce(v_src.reference, '') || ' : ' || v_motif || ')', auth.uid(), null);
    end if;
    insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action, new_values_json)
    values (auth.uid(), v_org, 'mandate', v_src.id, 'redrop_created',
            jsonb_build_object('redrop_mandate_id', v_new, 'redrop_reference', v_ref, 'motif', v_motif,
                               'mode', p_mode, 'link', v_link, 'comment', 'Redrop : ' || v_ref || ' (' || v_motif || ')'));

    -- Lancement ou lien
    if v_link then
      perform public.transition_mandate_status(v_new, 'drop_pending');
      v_token := translate(encode(gen_random_bytes(24), 'base64'), '+/=', '-_');
      insert into public.mandate_completion_tokens (mandate_id, token_hash, sent_to, created_by)
      values (v_new, encode(digest(v_token, 'sha256'), 'hex'), v_email, auth.uid());
      insert into public.beneficiary_email_outbox (mandate_id, kind, payload) values (v_new, 'completion', jsonb_build_object('token', v_token));
    else
      if coalesce(v_src.email_alert_enabled, false) and v_email is not null and btrim(v_email) <> '' then
        insert into public.beneficiary_email_outbox (mandate_id, kind) values (v_new, 'redrop');
      end if;
      v_res := public.redrop_launch(v_new);
      if not coalesce((v_res->>'ok')::boolean, false) then raise exception '%', v_res->>'error'; end if;
    end if;
  exception when others then
    return jsonb_build_object('ok', false, 'error', sqlerrm);
  end;

  return jsonb_build_object('ok', true, 'mandate_id', v_new, 'reference', v_ref, 'mode', p_mode, 'link_sent', v_link);
end $$;
revoke all on function public.manager_redrop_mandate(uuid, text, text, uuid[], uuid, jsonb, boolean) from public, anon;
grant execute on function public.manager_redrop_mandate(uuid, text, text, uuid[], uuid, jsonb, boolean) to authenticated;

-- 5. E-mails : ordre garanti par mandat + données « redrop » pour la fonction d'envoi ----------
create or replace function public.beneficiary_outbox_pending(p_token text, p_limit integer default 50)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.cron_token_ok(p_token) then raise exception 'Jeton invalide'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', o.id, 'kind', o.kind, 'token', o.payload->>'token',
      'email', b.email, 'first_name', b.first_name, 'last_name', b.last_name,
      'reference', m.reference, 'insurer_file_number', m.insurer_file_number,
      'organization', org.name, 'insurer', coalesce(i.name, nullif(m.requester_company_name, '')),
      'address', concat_ws(', ', m.address_line_1, nullif(concat_ws(' ', m.postal_code, m.city), '')),
      'slot_at', m.selected_slot_at,
      'is_redrop', (m.parent_mandate_id is not null and coalesce(m.redrop_count, 0) > 0),
      'expert_first_name', e.first_name, 'expert_last_name', e.last_name, 'expert_company', e.company_name,
      'still_assigned', (o.kind <> 'assigned' or m.assigned_expert_id::text = o.payload->>'expert_id'))
      order by o.created_at)
      from (select * from public.beneficiary_email_outbox x
             where x.status = 'pending' and x.attempts < 3
               -- un e-mail attend que le précédent du même mandat soit parti (bienvenue / redrop avant attribution)
               and not exists (select 1 from public.beneficiary_email_outbox y
                                where y.mandate_id = x.mandate_id and y.status = 'pending' and y.attempts < 3
                                  and (y.created_at, y.id) < (x.created_at, x.id))
             order by x.created_at
             limit least(greatest(coalesce(p_limit, 50), 1), 200)) o
      join public.mandates m on m.id = o.mandate_id
      left join public.beneficiaries b on b.id = m.beneficiary_id
      left join public.organizations org on org.id = m.insurance_org_id
      left join public.insurers i on i.id = m.insurer_id
      left join public.experts e on e.id = (o.payload->>'expert_id')::uuid), '[]'::jsonb);
end $$;
revoke all on function public.beneficiary_outbox_pending(text, integer) from public, anon, authenticated;

-- 6. Formulaire client : message adapté quand le redrop part tout seul --------------------------
do $do$
declare d text;
begin
  d := replace(pg_get_functiondef('public.completion_submit'::regproc),
    $x$'. Le mandat est prêt à être diffusé depuis la Liste de drop.',$x$,
    $x$case when v_m.redrop_target is not null then '. Le redrop part automatiquement.' else '. Le mandat est prêt à être diffusé depuis la Liste de drop.' end,$x$);
  execute d;
end $do$;
