-- Statistiques du rapport (archives expert) : le nombre de médias comptait l'ancien
-- tableau rdf_report_rooms.photos, qui n'est plus alimenté depuis que les médias sont
-- dans report_media. Il affichait donc toujours 0.
create or replace function public.expert_archive_detail(p_mandate_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_expert uuid := public.current_expert_id(); v_m public.mandates%rowtype; v_r public.rdf_reports%rowtype;
        v_org record; v_planned timestamptz; v_rooms int; v_photos int; v_words int;
begin
  if v_expert is null then raise exception 'Aucun profil expert trouvé pour cet utilisateur'; end if;
  select * into v_m from public.mandates where id = p_mandate_id;
  if not found or v_m.assigned_expert_id is distinct from v_expert then raise exception 'Archive introuvable'; end if;
  select * into v_r from public.rdf_reports where mandate_id = p_mandate_id order by submitted_at desc nulls last limit 1;
  if v_r.id is null then raise exception 'Aucun rapport envoyé pour ce mandat'; end if;
  select name, logo_url into v_org from public.organizations where id = v_m.insurance_org_id;
  v_planned := coalesce(v_m.selected_slot_at, v_m.slot_1_at);
  select count(*) into v_rooms from public.rdf_report_rooms where report_id = v_r.id;
  select count(*) into v_photos from public.report_media where mandate_id = v_m.id;
  v_words := case when trim(coalesce(v_r.rapport_conclusions,'')) = '' then 0
                  else array_length(regexp_split_to_array(trim(v_r.rapport_conclusions), '\s+'),1) end;

  insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action)
  values (auth.uid(), v_m.insurance_org_id, 'report', v_r.id, 'archive_viewed');

  return jsonb_build_object(
    'mandate_id', v_m.id, 'report_id', v_r.id, 'reference', v_m.reference, 'mandate_type', v_m.mandate_type,
    'organization', v_org.name, 'logo_url', v_org.logo_url, 'sent_at', v_r.submitted_at,
    'kpi', jsonb_build_object(
      'duree_intervention_min', case when v_m.started_at is not null and v_r.submitted_at is not null
                                     then round(extract(epoch from v_r.submitted_at - v_m.started_at)/60) end,
      'ecart_creneau_min', case when v_m.arrived_at is not null and v_planned is not null
                                then round(extract(epoch from v_m.arrived_at - v_planned)/60) end,
      'nb_pieces', v_rooms, 'nb_medias', v_photos, 'mots_conclusion', v_words,
      'nb_hypotheses', cardinality(coalesce(v_r.hypotheses,'{}'))),
    'nb_consultations', (select count(*) from public.activity_logs where entity_id = v_r.id and action = 'archive_viewed' and user_id = auth.uid()),
    'nb_envois', (select count(*) from public.activity_logs where entity_id = v_r.id and action = 'archive_sent' and user_id = auth.uid()),
    'nb_telechargements', (select count(*) from public.activity_logs where entity_id = v_r.id and action = 'archive_downloaded' and user_id = auth.uid()));
end $function$;
