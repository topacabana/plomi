-- Passage RDF -> RDFS : créer le RDFS de suite vaut validation du rapport RDF.
-- Le gestionnaire estime le rapport suffisant pour engager une recherche destructive :
-- le mandat RDF d'origine est donc validé et clôturé (archivé) dans la même transaction.
-- Si la clôture est refusée par la machine à états, rien n'est créé (tout est annulé).
create or replace function public.manager_create_rdfs_followup(
  p_mandate_id uuid, p_mode text, p_expert_id uuid default null, p_list_ids uuid[] default null)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_org uuid := public.current_user_organization_id();
  v_src public.mandates%rowtype;
  v_row jsonb;
  v_new uuid;
  v_ref text;
  v_res jsonb;
  v_new_ref text;
begin
  if not public.is_manager() then return jsonb_build_object('ok', false, 'error', 'Réservé aux gestionnaires.'); end if;
  if p_mode not in ('drop', 'assign') then return jsonb_build_object('ok', false, 'error', 'Mode inconnu (drop ou assign).'); end if;
  select * into v_src from public.mandates where id = p_mandate_id and insurance_org_id = v_org;
  if not found then return jsonb_build_object('ok', false, 'error', 'Mandat introuvable dans votre organisation.'); end if;
  if v_src.mandate_type::text <> 'rdf' then return jsonb_build_object('ok', false, 'error', 'Seul un mandat RDF peut donner lieu à un RDFS.'); end if;
  if not exists (select 1 from public.rdf_reports r where r.mandate_id = p_mandate_id and r.status in ('submitted', 'validated')) then
    return jsonb_build_object('ok', false, 'error', 'Le rapport RDF doit d''abord être reçu.');
  end if;
  select reference into v_ref from public.mandates where parent_mandate_id = p_mandate_id and status <> 'cancelled' limit 1;
  if v_ref is not null then return jsonb_build_object('ok', false, 'error', 'Un RDFS existe déjà pour ce dossier : ' || v_ref); end if;
  if p_mode = 'assign' and p_expert_id is null then return jsonb_build_object('ok', false, 'error', 'Choisissez l''expert à qui attribuer le RDFS.'); end if;
  v_new_ref := v_src.reference || '-S';
  while exists (select 1 from public.mandates where reference = v_new_ref) loop
    v_new_ref := v_src.reference || '-S' || (coalesce(nullif(regexp_replace(v_new_ref, '^.*-S', ''), ''), '1')::int + 1);
  end loop;

  v_row := to_jsonb(v_src)
    - array['id','reference','status','workflow_stage','visible_on_map','drop_at','expiry_at','assigned_at','closed_at',
            'closure_type','redrop_count','assigned_expert_id','expert_first_name','expert_last_name','started_at','dropped_by',
            'slot_1_at','slot_2_at','slot_3_at','selected_slot_at','target_list_ids','motif_abandon','date_abandon',
            'arrived_at','travel_time_min','travel_distance_km','travel_expert_id','travel_computed_at','travel_error',
            'presence_verified_at','presence_method','scheduled_date','scheduled_time_slot','scheduled_date_2','scheduled_date_3',
            'created_at','updated_at','import_id','created_by_user_id','parent_mandate_id','mandate_type'];
  v_row := v_row || jsonb_build_object(
    'id', gen_random_uuid(), 'created_at', now(), 'updated_at', now(), 'visible_on_map', false,
    'reference', v_new_ref, 'mandate_type', 'rdfs', 'status', 'draft', 'parent_mandate_id', v_src.id,
    'created_by_user_id', auth.uid(), 'redrop_count', 0, 'target_list_ids', '{}'::uuid[],
    'description', concat_ws(E'\n', 'RDFS faisant suite au RDF ' || v_src.reference || '.', v_src.description));
  insert into public.mandates select * from jsonb_populate_record(null::public.mandates, v_row) returning id into v_new;

  insert into public.activity_logs (user_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), 'mandate', v_src.id, 'rdfs_followup_created',
          jsonb_build_object('rdfs_mandate_id', v_new, 'rdfs_reference', v_new_ref, 'mode', p_mode));

  if p_mode = 'drop' then
    perform public.drop_mandate(v_new, p_list_ids);
  else
    perform public.transition_mandate_status(v_new, 'drop_pending');
    v_res := public.manual_assign_mandates(jsonb_build_array(jsonb_build_object('mandate_id', v_new, 'expert_id', p_expert_id)));
    if coalesce((v_res->>'assigned')::int, 0) = 0 then
      raise exception '%', coalesce(v_res->'errors'->0->>'error', 'Attribution impossible');
    end if;
  end if;

  -- Nouveau (29/11/2026) : le RDF d'origine est validé et clôturé (même transition que « Valider & clôturer »).
  if v_src.status::text = 'waiting_report' then
    perform public.transition_mandate_status(v_src.id, 'closed', null, 'Validé : suite en RDFS ' || v_new_ref, null, null);
  end if;

  return jsonb_build_object('ok', true, 'mandate_id', v_new, 'reference', v_new_ref, 'rdf_closed', v_src.status::text = 'waiting_report');
exception when others then
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end
$$;
