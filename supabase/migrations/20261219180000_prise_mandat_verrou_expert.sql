-- 19/12/2026 : un expert ne peut plus obtenir deux mandats en les prenant au même instant.
-- expert_claim_mandate contrôlait « vous avez déjà un mandat » avant tout verrou, et le seul verrou
-- portait sur le mandat demandé : deux appels simultanés sur deux mandats différents passaient le contrôle.
-- Correctif : verrouiller d'abord la ligne de l'expert (select … for update). Logique inchangée sinon.
CREATE OR REPLACE FUNCTION public.expert_claim_mandate(p_mandate_id uuid, p_selected_slot_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_expert_id  uuid;
    v_m          public.mandates%rowtype;
    v_assignment uuid;
    v_list_id    uuid;
begin
    -- Verrou sur la ligne de l'expert (19/12/2026) : deux prises simultanées du même expert
    -- sur deux mandats différents passaient toutes deux le contrôle « déjà un mandat ».
    -- La seconde attend désormais la fin de la première, puis refait le contrôle.
    select id into v_expert_id from public.experts where user_id = auth.uid() for update;
    if not found then
        raise exception 'Aucun profil expert trouvé pour cet utilisateur';
    end if;

    if exists (select 1 from public.cgu_versions c where c.is_current)
       and not exists (select 1 from public.experts e join public.cgu_versions c on c.version = e.cgu_version and c.is_current where e.id = v_expert_id) then
        raise exception 'Veuillez accepter les conditions générales d''utilisation avant de prendre un mandat';
    end if;

    if exists (select 1 from public.mandates
               where assigned_expert_id = v_expert_id and status in ('assigned','in_progress')) then
        raise exception 'Vous avez déjà un mandat à traiter : terminez-le avant d''en prendre un autre';
    end if;

    select * into v_m from public.mandates where id = p_mandate_id for update;
    if not found then
        raise exception 'Mandat introuvable : %', p_mandate_id;
    end if;
    if v_m.status not in ('dropped','redrop') then
        raise exception 'Ce mandat n''est plus disponible (statut actuel : %)', v_m.status;
    end if;

    if cardinality(v_m.target_list_ids) > 0 then
        v_list_id := public.current_expert_matching_list(v_m.target_list_ids);
        if v_list_id is null then
            raise exception 'Ce mandat est réservé à d''autres listes d''experts';
        end if;
    end if;

    if coalesce(v_m.slot_1_at, v_m.slot_2_at, v_m.slot_3_at) is not null then
        if p_selected_slot_at is null then
            raise exception 'Veuillez choisir un créneau';
        end if;
        if p_selected_slot_at is distinct from v_m.slot_1_at
           and p_selected_slot_at is distinct from v_m.slot_2_at
           and p_selected_slot_at is distinct from v_m.slot_3_at then
            raise exception 'Créneau invalide pour ce mandat';
        end if;
    end if;

    perform public.transition_mandate_status(
        p_mandate_id, 'assigned', v_expert_id, null,
        case when v_m.status = 'redrop' then 'redrop'::assignment_type else 'automatic'::assignment_type end
    );

    update public.mandates set selected_slot_at = p_selected_slot_at where id = p_mandate_id;

    select id into v_assignment
    from public.mandate_assignments
    where mandate_id = p_mandate_id and expert_id = v_expert_id and status = 'accepted'
    order by assigned_at desc limit 1;

    if v_list_id is not null then
        update public.mandate_assignments set list_id = v_list_id where id = v_assignment;
    end if;

    return v_assignment;
end;
$function$;
