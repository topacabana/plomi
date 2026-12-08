-- Engagement de l'expert au clic sur « Commencer le rapport » (08/12/2026)
--
-- Règles métier :
--  * Avant « Commencer le rapport » (statut assigned) :
--      - l'expert peut REFUSER le mandat, justification obligatoire, SANS suspension ;
--      - le gestionnaire peut retirer l'attribution (retour en Liste de drop) pour corriger une erreur.
--  * Après « Commencer le rapport » (started_at renseigné) :
--      - l'expert peut abandonner : suspension jusqu'au contrôle d'un gestionnaire (inchangé) ;
--      - le gestionnaire ne peut plus retirer l'attribution ni remettre le mandat en drop
--        (clôture et suspension restent possibles).

-- 1. Refus avant début / abandon après début
create or replace function public.expert_abandon_internal(p_mandate_id uuid, p_motif text, p_reason text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_expert uuid := public.current_expert_id(); v_m public.mandates%rowtype; v_expert_name text;
begin
  if v_expert is null then raise exception 'Aucun profil expert trouvé pour cet utilisateur'; end if;
  if nullif(trim(coalesce(p_motif,'')), '') is null then raise exception 'La justification est obligatoire'; end if;
  select * into v_m from public.mandates where id = p_mandate_id for update;
  if not found then raise exception 'Mandat introuvable'; end if;
  if v_m.assigned_expert_id is distinct from v_expert then raise exception 'Ce mandat ne vous est pas attribué'; end if;
  if v_m.status not in ('assigned','in_progress') then
    raise exception 'Ce mandat ne peut plus être refusé ou abandonné (statut actuel : %)', v_m.status;
  end if;

  update public.mandate_assignments set status = 'refused', refused_at = now(), comment = trim(p_motif)
   where mandate_id = p_mandate_id and expert_id = v_expert and status in ('pending','accepted');

  -- L'expert a été missionné pour cette organisation : il entre dans sa base
  insert into public.org_experts (organization_id, expert_id, source)
  values (v_m.insurance_org_id, v_expert, 'intervention')
  on conflict (organization_id, expert_id) do nothing;

  if v_m.status = 'assigned' and v_m.started_at is null then
    -- REFUS avant « Commencer le rapport » : retour en Liste de drop, pas de suspension
    perform public.transition_mandate_status(p_mandate_id, 'drop_pending', null, 'Refus expert : ' || trim(p_motif));
    insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
    values (v_expert, 'mandate_refused', p_mandate_id,
            jsonb_build_object('motif', trim(p_motif), 'from_status', v_m.status, 'kind', 'refus_avant_debut'));
    select trim(concat_ws(' ', first_name, last_name)) into v_expert_name from public.experts where id = v_expert;
    insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
    select up.id, p_mandate_id, 'status_change', 'Mandat refusé par l''expert',
           'Mandat ' || coalesce(v_m.reference, '') || ' refusé par ' || coalesce(nullif(v_expert_name, ''), 'l''expert')
             || ' avant le début du rapport : ' || trim(p_motif) || '. Il est revenu en Liste de drop.',
           'in_app', false, now(), 'mandate', p_mandate_id, 'mandate_details'
      from public.user_profiles up
     where up.organization_id = v_m.insurance_org_id and up.role = 'gestionnaire_assurance';
    return;
  end if;

  -- ABANDON après « Commencer le rapport » : retour en drop + suspension (règle inchangée)
  perform public.transition_mandate_status(p_mandate_id, 'drop_pending', null, 'Abandon expert : ' || trim(p_motif));
  insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
  values (v_expert, 'mandate_refused', p_mandate_id, jsonb_build_object('motif', trim(p_motif), 'from_status', v_m.status, 'kind', 'abandon_apres_debut')),
         (v_expert, 'redrop_caused', p_mandate_id, jsonb_build_object('reason', 'abandon'));
  perform public.expert_suspend_internal(
    v_expert, p_reason || ' (mandat ' || coalesce(v_m.reference, '') || ' : ' || trim(p_motif) || ')', null, null);
end $function$;

-- 2. Verrou du gestionnaire après « Commencer le rapport »
--    Patch ciblé de transition_mandate_status : garde insérée juste avant le contrôle des transitions autorisées.
do $do$
declare
  d text := pg_get_functiondef('public.transition_mandate_status(uuid, mandate_status, uuid, text, assignment_type, uuid[])'::regprocedure);
  a text := '    if not (p_new_status = any(v_allowed)) then';
  g text :=
'    -- Engagement : une fois le rapport commencé, seul l''expert attribué (abandon = suspension)
    -- ou le système peut remettre le mandat en drop ou le réattribuer.
    if p_new_status in (''drop_pending'',''dropped'',''redrop'',''assigned'')
       and v_current in (''in_progress'',''suspended'')
       and exists (select 1 from public.mandates where id = p_mandate_id and started_at is not null)
       and auth.uid() is not null
       and public.current_expert_id() is distinct from v_expert then
        raise exception ''Rapport commencé par l''''expert : l''''attribution est verrouillée (seules la clôture ou la suspension restent possibles)'';
    end if;
';
begin
  if position(a in d) = 0 then raise exception 'transition_mandate_status : point d''insertion introuvable'; end if;
  if position('l''''attribution est verrouillée' in d) > 0 then return; end if;  -- déjà appliqué
  execute replace(d, a, g || a);
end $do$;
