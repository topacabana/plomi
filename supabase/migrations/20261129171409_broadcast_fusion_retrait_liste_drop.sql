-- Message groupé : « Retrait en liste de drop » et « Sortir du cloud » fusionnés en une seule action.
-- Les deux renvoyaient le mandat en liste de drop (drop_pending) ; seule différence : un mandat attribué
-- ou en cours est d'abord retiré à son expert (prévenu), un mandat sur la carte est simplement sorti du cloud.
-- p_uncloud est conservé pour compatibilité (même effet que p_unassign).
create or replace function public.manager_broadcast(
  p_type text, p_audience text, p_message text, p_mandate_ids uuid[] default '{}'::uuid[],
  p_unassign boolean default false, p_uncloud boolean default false, p_expert_ids uuid[] default null::uuid[])
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_id uuid := gen_random_uuid(); v_title text;
    v_recipients int := 0; v_unassigned int := 0; v_uncloud int := 0; v_m record;
    v_targeted boolean := cardinality(coalesce(p_expert_ids,'{}')) > 0;
begin
    if auth.uid() is null then raise exception 'Utilisateur non connecté'; end if;
    if not public.is_manager() then raise exception 'Le message groupé est réservé aux gestionnaires'; end if;
    if not public.is_supervisor() then raise exception 'Réservé au superviseur' using errcode = '42501'; end if;

    v_title := case p_type when 'alerte' then 'Alerte' when 'anomalie' then 'Anomalie' when 'nouveautes' then 'Nouveautés' end;
    if v_title is null then raise exception 'Type de message invalide : %', p_type; end if;
    if not v_targeted and coalesce(p_audience,'') not in ('connected','all','assigned') then raise exception 'Destinataires invalides : %', p_audience; end if;
    if nullif(trim(coalesce(p_message,'')), '') is null then raise exception 'Le message est obligatoire'; end if;
    if (p_unassign or p_uncloud or (not v_targeted and p_audience = 'assigned')) and cardinality(coalesce(p_mandate_ids,'{}')) = 0 then
        raise exception 'Cochez au moins un mandat';
    end if;
    if not v_targeted and p_audience = 'assigned' and not exists (
        select 1 from public.mandates m where m.id = any(p_mandate_ids) and m.assigned_expert_id is not null) then
        raise exception 'Aucun expert n''est attribué aux mandats cochés';
    end if;

    -- Destinataires : experts choisis (Liste d'experts), experts attribués aux mandats cochés, connectés ou tous
    insert into public.notifications (user_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
    select e.user_id, 'message', v_title, trim(p_message), 'in_app', false, now(), 'broadcast', v_id, 'dashboard'
      from public.experts e
     where e.user_id is not null
       and (case when v_targeted then e.id = any(p_expert_ids)
                 when p_audience = 'assigned' then e.id in (select m.assigned_expert_id from public.mandates m
                                                             where m.id = any(p_mandate_ids) and m.assigned_expert_id is not null)
                 else (p_audience = 'all' or e.status_experts = 'connecte') end);
    get diagnostics v_recipients = row_count;

    -- Retrait en liste de drop des mandats cochés (une seule action) :
    --  attribués / en cours -> retirés à l'expert (prévenu) ; sur la carte (dropped / redrop) -> sortis du cloud.
    if p_unassign or p_uncloud then
        for v_m in select m.id, m.reference, m.status, e.user_id as expert_user
                     from public.mandates m left join public.experts e on e.id = m.assigned_expert_id
                    where m.id = any(p_mandate_ids) and m.status in ('assigned','in_progress','dropped','redrop') loop
            if v_m.status in ('assigned','in_progress') then
                if v_m.expert_user is not null then
                    insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
                    values (v_m.expert_user, v_m.id, 'status_change', 'Attribution retirée',
                            'Le mandat ' || coalesce(v_m.reference,'') || ' vous a été retiré. ' || trim(p_message),
                            'in_app', false, now(), 'broadcast', v_id, 'mandate');
                end if;
                v_unassigned := v_unassigned + 1;
            else
                v_uncloud := v_uncloud + 1;
            end if;
            perform public.transition_mandate_status(v_m.id, 'drop_pending', null, 'Retrait en liste de drop : ' || trim(p_message), null, null);
        end loop;
    end if;

    insert into public.activity_logs (user_id, entity_type, entity_id, action, new_values_json)
    values (auth.uid(), 'broadcast', v_id, 'group_message',
            jsonb_build_object('type', p_type, 'audience', case when v_targeted then 'selected' else p_audience end,
                               'message', trim(p_message), 'recipients', v_recipients, 'expert_ids', p_expert_ids,
                               'mandate_ids', p_mandate_ids, 'unassign', p_unassign, 'unassigned', v_unassigned,
                               'uncloud', p_uncloud, 'uncloud_count', v_uncloud));

    return jsonb_build_object('broadcast_id', v_id, 'recipients', v_recipients, 'unassigned', v_unassigned, 'uncloud', v_uncloud);
end;
$function$;
