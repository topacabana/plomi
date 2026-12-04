-- 1. Statistiques des experts : fenêtre glissante de 6 mois par défaut (décision du 04/12/2026).
--    Sans date de début, recruitment_expert_stats calcule sur les 6 derniers mois (avant : depuis 2000),
--    pour qu'un expert ne vive pas sur son « rush de prise de poste ». Une période choisie reste respectée.
--    La réponse indique la période réellement utilisée (period_start / period_end).
-- 2. Zone de danger « Archiver et supprimer des données » : limitée aux mandats clôturés depuis plus
--    de 5 ans (durée de conservation), quelle que soit la date envoyée par l'application. Les traces de
--    performance des experts sont conservées (mandate_id remis à null), comme pour le super archivage.

create or replace function public.recruitment_expert_stats(p_expert_id uuid, p_start date default null::date, p_end date default null::date, p_type text default null::text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_user uuid; t0 timestamptz := coalesce(p_start::timestamptz, now() - interval '6 months'); t1 timestamptz := (coalesce(p_end, current_date) + 1)::timestamptz;
        v_months numeric; v jsonb;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  select user_id into v_user from public.experts where id = p_expert_id;
  select greatest(1, extract(epoch from (t1 - greatest(t0, min(r.submitted_at)))) / (86400 * 30.44)) into v_months
    from public.rdf_reports r where r.created_by = v_user;
  with rep as (
    select r.*, m.mandate_type::text mt, m.started_at
      from public.rdf_reports r join public.mandates m on m.id = r.mandate_id
     where r.created_by = v_user and r.status in ('submitted','validated','completed')
       and r.submitted_at >= t0 and r.submitted_at < t1
       and (p_type is null or m.mandate_type::text = p_type))
  select jsonb_build_object(
    'period_start', t0::date,
    'period_end', (t1 - interval '1 day')::date,
    'period_default', p_start is null,
    'nb_visio', (select count(*) from rep where mt = 'visio'),
    'nb_rdf',   (select count(*) from rep where mt = 'rdf'),
    'nb_rdfs',  (select count(*) from rep where mt = 'rdfs'),
    'duree_rdf',  (select round(avg(extract(epoch from submitted_at - started_at) / 60)::numeric) from rep where mt = 'rdf' and started_at is not null),
    'duree_rdfs', (select round(avg(extract(epoch from submitted_at - started_at) / 60)::numeric) from rep where mt = 'rdfs' and started_at is not null),
    'duree_visio',(select round(avg(extract(epoch from submitted_at - started_at) / 60)::numeric) from rep where mt = 'visio' and started_at is not null),
    'rdf_mois',  round((select count(*) from rep where mt = 'rdf') / coalesce(v_months, 1), 1),
    'rdfs_mois', round((select count(*) from rep where mt = 'rdfs') / coalesce(v_months, 1), 1),
    'note_client', (select rating from public.experts where id = p_expert_id),
    'reactivite_min', (select round(avg_response_time_min) from public.expert_kpis where expert_id = p_expert_id),
    'completude', (public.expert_quality_stats(p_expert_id, t0, t1))->'completude',
    'fiabilite', (public.expert_quality_stats(p_expert_id, t0, t1))->'fiabilite',
    'fiabilite_detail', (public.expert_quality_stats(p_expert_id, t0, t1))->'fiabilite_detail',
    'disponibilite', (public.expert_quality_stats(p_expert_id, t0, t1))->'disponibilite',
    'contract_type', (select contract_type from public.experts where id = p_expert_id),
    'temps_deplacement_min', (select round(avg(m.travel_time_min)) from public.mandates m
                               where m.travel_expert_id = p_expert_id and m.travel_time_min is not null
                                 and coalesce(m.assigned_at, m.created_at) >= t0 and coalesce(m.assigned_at, m.created_at) < t1),
    'respect_creneaux', (select round(100.0 * count(*) filter (where m.arrived_at <= coalesce(m.selected_slot_at, m.slot_1_at) + interval '15 minutes') / nullif(count(*), 0))
                           from public.mandates m where m.assigned_expert_id = p_expert_id and m.arrived_at is not null
                            and coalesce(m.selected_slot_at, m.slot_1_at) is not null and m.arrived_at >= t0 and m.arrived_at < t1),
    'ecart_arrivee_min', (select round(avg(extract(epoch from m.arrived_at - coalesce(m.selected_slot_at, m.slot_1_at)) / 60)::numeric)
                           from public.mandates m where m.assigned_expert_id = p_expert_id and m.arrived_at is not null
                            and coalesce(m.selected_slot_at, m.slot_1_at) is not null and m.arrived_at >= t0 and m.arrived_at < t1),
    'non_collecte', jsonb_build_array(
                                      'Note assurance moyenne', 'Valeur moyenne de devis', 'Note PLOMI'))
  into v;
  if p_start is not null or p_end is not null or p_type is not null then
    insert into public.activity_logs (user_id, entity_type, entity_id, action, new_values_json)
    values (auth.uid(), 'broadcast', p_expert_id, 'recruitment_stats_viewed',
            jsonb_build_object('start', p_start, 'end', p_end, 'type', p_type));
  end if;
  return v;
end $function$;

create or replace function public.supervisor_archive_mandates(p_before timestamp with time zone, p_purge boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_org uuid; v_ids uuid[]; v_archive jsonb; v_files int := 0;
        -- Jamais plus récent que 5 ans, quelle que soit la date demandée
        v_before timestamptz := least(coalesce(p_before, 'infinity'::timestamptz), now() - interval '5 years');
begin
  if not public.is_supervisor() then raise exception 'Accès réservé au superviseur' using errcode = '42501'; end if;
  select organization_id into v_org from user_profiles where id = auth.uid();
  select coalesce(array_agg(id), '{}') into v_ids from mandates
   where insurance_org_id = v_org and status::text in ('closed', 'cancelled')
     and coalesce(closed_at, updated_at) < v_before;

  if not p_purge then
    select jsonb_build_object(
      'exported_at', now(), 'organization_id', v_org, 'before', v_before, 'count', cardinality(v_ids),
      'mandates', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object(
          'beneficiary', (select to_jsonb(b) from beneficiaries b where b.id = m.beneficiary_id),
          'history', (select coalesce(jsonb_agg(to_jsonb(h) order by h.created_at), '[]') from mandate_history h where h.mandate_id = m.id),
          'assignments', (select coalesce(jsonb_agg(to_jsonb(a)), '[]') from mandate_assignments a where a.mandate_id = m.id),
          'reports', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from rdf_reports r where r.mandate_id = m.id),
          'report_rooms', (select coalesce(jsonb_agg(to_jsonb(r)), '[]') from rdf_report_rooms r where r.mandate_id = m.id),
          'interventions', (select coalesce(jsonb_agg(to_jsonb(i)), '[]') from interventions i where i.mandate_id = m.id),
          'documents', (select coalesce(jsonb_agg(to_jsonb(d)), '[]') from documents d where d.mandate_id = m.id),
          'media', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from report_media x where x.mandate_id = m.id)
        ) order by m.created_at) from mandates m where m.id = any(v_ids)), '[]'))
      into v_archive;
    return v_archive;
  end if;

  insert into storage_purge_queue (bucket, path, reason)
  select o.bucket_id, o.name, 'mandates_purge'
    from storage.objects o
   where o.bucket_id = 'documents'
     and split_part(o.name, '/', 1) = 'rapports'
     and split_part(o.name, '/', 2) = any (select x::text from unnest(v_ids) x)
     and not exists (select 1 from storage_purge_queue q where q.bucket = o.bucket_id and q.path = o.name and q.done_at is null);
  get diagnostics v_files = row_count;

  -- Traces de performance des experts conservées (fenêtre glissante), détachées du mandat
  update expert_performance_logs set mandate_id = null where mandate_id = any(v_ids);

  delete from activity_logs l
   where (l.entity_type = 'mandate' and l.entity_id = any(v_ids))
      or (l.entity_type = 'report' and l.entity_id in (select r.id from rdf_reports r where r.mandate_id = any(v_ids)))
      or (l.entity_type = 'assignment' and l.entity_id in (select a.id from mandate_assignments a where a.mandate_id = any(v_ids)));
  delete from mandates where id = any(v_ids);
  insert into activity_logs (user_id, action, entity_type, entity_id, new_values_json)
  values (auth.uid(), 'mandates_purged', 'user', auth.uid(),
          jsonb_build_object('count', cardinality(v_ids), 'before', v_before, 'files_queued', v_files));
  return jsonb_build_object('deleted', cardinality(v_ids), 'files_queued', v_files);
end $function$;
