-- Vue des mandats de l'expert connecté : ajout de engaged_at (accueil de l'app expert : refuser ou abandonner).
create or replace view public.my_active_mandates with (security_invoker = true) as
 SELECT id, reference, insurance_org_id, created_by_user_id, beneficiary_id, customer_category, mandate_type,
    remuneration_mode, title, description, sinister_type, priority, status, visible_on_map,
    secondary_contact_first_name, secondary_contact_last_name, secondary_contact_mobile, secondary_contact_phone,
    secondary_contact_role, preferred_date, preferred_time, address_line_1, address_line_2, postal_code, city, country,
    latitude, longitude, location_type, residence_type, floor, entry_code, affected_rooms, affected_surfaces, defect_type,
    damaged_goods_value, covering_type, appliance_type, installation_type, prerequisites, sms_alert_enabled, comments,
    symptoms, incident_date, drop_at, expiry_at, assigned_at, closed_at, redrop_count, internal_notes, created_at,
    updated_at, scheduled_date, scheduled_time_slot, scheduled_date_2, scheduled_date_3, workflow_stage,
    assigned_expert_id, motif_abandon, date_abandon, expert_first_name, expert_last_name, started_at, dropped_by,
    slot_1_at, slot_2_at, slot_3_at, selected_slot_at, target_list_ids, engaged_at
   FROM mandates m
  WHERE assigned_expert_id = current_expert_id() AND status = ANY (ARRAY['assigned'::mandate_status, 'in_progress'::mandate_status]);

-- L'engagement se fait à l'ouverture de la page de lancement (après la confirmation sur l'accueil) :
-- c'est expert_launch_data qui révèle les coordonnées du bénéficiaire et l'itinéraire.
do $patch$
declare d text := pg_get_functiondef('public.expert_launch_data'::regproc); n text;
begin
  n := replace(d, $o$  select jsonb_build_object($o$,
$n$  if v_m.engaged_at is null and v_m.status in ('assigned', 'in_progress') then
    perform public.expert_engage_mandate(p_mandate_id);
  end if;
  select jsonb_build_object($n$);
  if n = d then raise exception 'Patch expert_launch_data introuvable'; end if;
  d := n;
  n := replace(d, $o$'arrived_at', m.arrived_at, 'started_at', m.started_at)$o$,
                  $n$'arrived_at', m.arrived_at, 'started_at', m.started_at, 'engaged_at', m.engaged_at)$n$);
  if n = d then raise exception 'Patch expert_launch_data (engaged_at) introuvable'; end if;
  execute n;
end
$patch$;
