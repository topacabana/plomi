-- 10/12/2026 — Engagement de l'expert au clic « Commencer le rapport » (accueil) et suspension qui retire les attributions.
--
-- 1. L'expert s'engage quand il clique « Commencer le rapport » sur l'accueil : c'est là que s'affichent les
--    coordonnées du bénéficiaire et l'itinéraire. Le passage en in_progress (started_at) reste au bouton
--    « Commencer l'expertise », après le code de présence. Nouvelle colonne engaged_at :
--      - avant l'engagement : l'expert peut refuser (justifié, sans suspension), le gestionnaire peut retirer ;
--      - après : abandon = suspension, et le gestionnaire ne peut plus retirer ni réattribuer à un autre expert.
-- 2. Toute suspension d'expert (abandon, rapport refusé, suspension manuelle) remet en Liste de drop tous ses
--    mandats attribués et non engagés. Les mandats engagés ou en cours restent à l'expert.

alter table public.mandates add column if not exists engaged_at timestamptz;
comment on column public.mandates.engaged_at is
  'Engagement de l''expert : clic « Commencer le rapport » (accueil). Verrouille l''attribution ; abandon ensuite = suspension.';

-- Nouveau type d'événement pour les indicateurs de l'expert
alter table public.expert_performance_logs drop constraint expert_performance_logs_event_type_check;
alter table public.expert_performance_logs add constraint expert_performance_logs_event_type_check
  check (event_type = any (array['mandate_assigned','mandate_accepted','mandate_refused','mandate_expired','mandate_completed',
    'redrop_caused','intervention_started','intervention_completed','report_submitted','report_validated','report_rejected',
    'arrived_on_site','expert_suspended','expert_reinstated','presence_code_sent','presence_verified','presence_locked',
    'mandate_engaged']));

-- Mandats déjà démarrés : engagés à la date de démarrage
update public.mandates set engaged_at = started_at where engaged_at is null and started_at is not null;

-- 1a. Engagement
create or replace function public.expert_engage_mandate(p_mandate_id uuid)
returns timestamptz language plpgsql security definer set search_path to 'public'
as $function$
declare v_expert uuid := public.current_expert_id(); v_m public.mandates%rowtype;
begin
  if v_expert is null then raise exception 'Aucun profil expert trouvé pour cet utilisateur'; end if;
  select * into v_m from public.mandates where id = p_mandate_id for update;
  if not found then raise exception 'Mandat introuvable'; end if;
  if v_m.assigned_expert_id is distinct from v_expert then raise exception 'Ce mandat ne vous est pas attribué'; end if;
  if v_m.status not in ('assigned', 'in_progress') then
    raise exception 'Ce mandat ne peut pas être commencé (statut actuel : %)', v_m.status;
  end if;
  if v_m.engaged_at is not null then return v_m.engaged_at; end if;

  update public.mandates set engaged_at = now() where id = p_mandate_id;
  insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), v_m.insurance_org_id, 'mandate', p_mandate_id, 'expert_engaged',
          jsonb_build_object('expert_id', v_expert, 'status', v_m.status));
  insert into public.expert_performance_logs (expert_id, event_type, mandate_id)
  values (v_expert, 'mandate_engaged', p_mandate_id);
  return now();
end
$function$;
revoke all on function public.expert_engage_mandate(uuid) from public, anon;
grant execute on function public.expert_engage_mandate(uuid) to authenticated;

-- 1b. Démarrage (code de présence validé) : vaut engagement s'il n'a pas eu lieu
create or replace function public.expert_start_mandate(p_mandate_id uuid)
returns void language plpgsql security definer set search_path to 'public'
as $function$
declare v_expert uuid := public.current_expert_id(); v_m public.mandates%rowtype;
begin
    if v_expert is null then raise exception 'Aucun profil expert trouvé pour cet utilisateur'; end if;
    select * into v_m from public.mandates where id = p_mandate_id for update;
    if not found then raise exception 'Mandat introuvable'; end if;
    if v_m.assigned_expert_id is distinct from v_expert then
        raise exception 'Ce mandat ne vous est pas attribué';
    end if;
    if v_m.status <> 'assigned' then
        raise exception 'Le rapport ne peut être démarré que pour un mandat attribué (statut actuel : %)', v_m.status;
    end if;
    if public.app_setting_bool('presence_verification_required')
       and v_m.mandate_type::text <> 'visio' and v_m.presence_verified_at is null then
        raise exception 'Vérification de présence requise : saisissez le code reçu par le bénéficiaire (ou cochez la décharge s''il n''a pas d''e-mail)';
    end if;
    perform public.transition_mandate_status(p_mandate_id, 'in_progress');
    update public.mandates set engaged_at = coalesce(engaged_at, now()) where id = p_mandate_id;
    insert into public.expert_performance_logs (expert_id, event_type, mandate_id)
    values (v_expert, 'intervention_started', p_mandate_id);
end;
$function$;

-- 1c. Machine à états : le verrou porte sur l'engagement ; engaged_at remis à zéro quand le mandat quitte l'expert
do $patch$
declare d text := pg_get_functiondef('public.transition_mandate_status'::regproc); n text;
begin
  n := replace(d,
$o$    if p_new_status in ('drop_pending','dropped','redrop','assigned')
       and v_current in ('in_progress','suspended')
       and exists (select 1 from public.mandates where id = p_mandate_id and started_at is not null)
       and auth.uid() is not null$o$,
$n$    if p_new_status in ('drop_pending','dropped','redrop','assigned')
       and v_current in ('assigned','in_progress','suspended')
       and exists (select 1 from public.mandates where id = p_mandate_id
                    and (engaged_at is not null or started_at is not null))
       and not (p_new_status = 'assigned' and p_expert_id is not distinct from v_expert)
       and auth.uid() is not null$n$);
  if n = d then raise exception 'Patch transition_mandate_status : garde d''engagement introuvable'; end if;
  d := n;
  n := replace(d,
$o$        assigned_expert_id = case
$o$,
$n$        engaged_at = case
            when p_new_status in ('drop_pending','redrop') then null
            when p_new_status = 'assigned' and p_expert_id is distinct from v_expert then null
            else engaged_at end,
        assigned_expert_id = case
$n$);
  if n = d then raise exception 'Patch transition_mandate_status : clause assigned_expert_id introuvable'; end if;
  execute n;
end
$patch$;

-- 1d. Refus / abandon : la frontière est l'engagement
do $patch$
declare d text := pg_get_functiondef('public.expert_abandon_internal'::regproc); n text;
begin
  n := replace(d, $o$if v_m.status = 'assigned' and v_m.started_at is null then$o$,
                  $n$if v_m.status = 'assigned' and v_m.started_at is null and v_m.engaged_at is null then$n$);
  if n = d then raise exception 'Patch expert_abandon_internal : condition introuvable'; end if;
  -- texte dans une chaîne SQL : l'apostrophe est doublée
  n := replace(n, 'avant le début du rapport', 'avant d''''avoir commencé le rapport');
  execute n;
end
$patch$;

-- 2. Suspension : tous les mandats attribués et non engagés repartent en Liste de drop
create or replace function public.expert_suspend_internal(p_expert_id uuid, p_reason text, p_by uuid default null, p_mandate_id uuid default null)
returns void language plpgsql security definer set search_path to 'public'
as $function$
declare r record;
begin
  update public.experts
     set status_before_suspension = case when status_experts = 'suspendu' then status_before_suspension else status_experts end,
         status_experts = 'suspendu', suspended_at = now(), suspension_reason = p_reason, suspended_by = p_by
   where id = p_expert_id;

  -- Le mandat à l'origine de la suspension (s'il est encore attribué) et tous les autres mandats
  -- attribués non engagés de l'expert. Un échec sur un mandat (verrou d'un autre gestionnaire…)
  -- n'empêche pas la suspension : le mandat reste attribué et les gestionnaires sont prévenus.
  for r in select id, reference, insurance_org_id from public.mandates
            where assigned_expert_id = p_expert_id and status = 'assigned'
              and (id = p_mandate_id or (engaged_at is null and started_at is null)) loop
    begin
      update public.mandate_assignments
         set status = 'expired', comment = coalesce(comment, 'Expert suspendu : ' || p_reason)
       where mandate_id = r.id and expert_id = p_expert_id and status in ('pending','accepted');
      perform public.transition_mandate_status(r.id, 'drop_pending', null, 'Expert suspendu : ' || p_reason);
    exception when others then
      perform public.notify_managers(r.insurance_org_id, 'system', r.reference || ' : retrait impossible',
        'L''expert est suspendu mais le mandat n''a pas pu revenir en Liste de drop (' || sqlerrm || '). À retirer à la main.',
        r.id, 'mandate', r.id, 'mandate_details', null);
    end;
  end loop;

  insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
  values (p_expert_id, 'expert_suspended', p_mandate_id, jsonb_build_object('reason', p_reason, 'by', p_by));
end
$function$;

-- La suspension manuelle délègue désormais le retrait des mandats à expert_suspend_internal
create or replace function public.suspend_expert(p_expert_id uuid, p_motif text, p_mandate_id uuid default null)
returns integer language plpgsql security definer set search_path to 'public'
as $function$
declare v_org uuid := public.current_user_organization_id(); v_before int; v_after int;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  if not public.is_supervisor() then raise exception 'Réservé au superviseur' using errcode = '42501'; end if;
  if nullif(trim(coalesce(p_motif, '')), '') is null then raise exception 'Motif obligatoire pour suspendre un expert'; end if;
  if not exists (select 1 from public.org_experts where organization_id = v_org and expert_id = p_expert_id) then
    raise exception 'Expert hors de votre organisation';
  end if;
  select count(*) into v_before from public.mandates where assigned_expert_id = p_expert_id and status = 'assigned';
  perform public.expert_suspend_internal(p_expert_id, trim(p_motif), auth.uid(), p_mandate_id);
  select count(*) into v_after from public.mandates where assigned_expert_id = p_expert_id and status = 'assigned';
  return v_before - v_after;
end
$function$;
