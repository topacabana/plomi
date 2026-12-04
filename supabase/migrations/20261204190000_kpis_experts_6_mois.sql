-- Compteurs de performance des experts (table expert_kpis) sur une fenêtre glissante de 6 mois
-- (décision du 04/12/2026 : un expert ne vit pas sur son « rush de prise de poste »).
-- Restent « à l'instant » : mandats en cours, activité des 30 derniers jours, dernière activité.
-- La fenêtre glisse : recalcul de tous les experts chaque nuit (02:11 UTC).
create or replace function public.recalculate_expert_kpis(p_expert_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_since constant timestamptz := now() - interval '6 months';
  v_total_mandates integer;
  v_mandates_in_progress integer;
  v_mandates_completed integer;
  v_mandates_refused integer;
  v_redrop_caused integer;
  v_avg_response_time_min numeric;
  v_avg_intervention_duration_min numeric;
  v_avg_rating numeric;
  v_reports_submitted integer;
  v_reports_validated integer;
  v_reports_rejected integer;
  v_report_validation_rate numeric;
  v_mandates_last_30d integer;
  v_reports_last_30d integer;
  v_last_report_at timestamptz;
  v_last_activity_at timestamptz;
begin
  select count(*) into v_total_mandates
  from public.mandate_assignments
  where expert_id = p_expert_id and status in ('accepted', 'pending', 'refused')
    and assigned_at >= v_since;

  select count(*) into v_mandates_in_progress
  from public.mandate_assignments ma
  join public.mandates m on m.id = ma.mandate_id
  where ma.expert_id = p_expert_id and ma.status = 'accepted'
    and m.status in ('assigned', 'in_progress');

  select count(*) into v_mandates_completed
  from public.mandate_assignments ma
  join public.mandates m on m.id = ma.mandate_id
  where ma.expert_id = p_expert_id and ma.status = 'accepted'
    and m.status in ('closed') and ma.assigned_at >= v_since;

  select count(*) into v_mandates_refused
  from public.mandate_assignments
  where expert_id = p_expert_id and status = 'refused' and assigned_at >= v_since;

  begin
    select coalesce(count(*), 0) into v_redrop_caused
    from public.expert_performance_logs
    where expert_id = p_expert_id and event_type = 'redrop_caused' and created_at >= v_since;
  exception when undefined_table then
    v_redrop_caused := 0;
  end;

  if v_redrop_caused = 0 then
    select coalesce(sum(m.redrop_count), 0) into v_redrop_caused
    from public.mandate_assignments ma
    join public.mandates m on m.id = ma.mandate_id
    where ma.expert_id = p_expert_id and ma.status = 'refused' and ma.assigned_at >= v_since;
  end if;

  select coalesce(avg(extract(epoch from (ma.accepted_at - ma.assigned_at)) / 60), 0)
  into v_avg_response_time_min
  from public.mandate_assignments ma
  where ma.expert_id = p_expert_id and ma.status = 'accepted'
    and ma.accepted_at is not null and ma.assigned_at is not null and ma.assigned_at >= v_since;

  select coalesce(avg(extract(epoch from (i.actual_end_at - i.actual_start_at)) / 60), 0)
  into v_avg_intervention_duration_min
  from public.interventions i
  where i.expert_id = p_expert_id
    and i.actual_start_at is not null and i.actual_end_at is not null and i.actual_start_at >= v_since;

  if v_avg_intervention_duration_min = 0 then
    select coalesce(avg(extract(epoch from (r.submitted_at - m.started_at)) / 60), 0)
      into v_avg_intervention_duration_min
      from public.rdf_reports r
      join public.experts e on e.user_id = r.created_by
      join public.mandates m on m.id = r.mandate_id
     where e.id = p_expert_id and r.submitted_at is not null and m.started_at is not null
       and r.submitted_at > m.started_at and r.submitted_at >= v_since;
  end if;

  select coalesce(rating, 0) into v_avg_rating
  from public.experts where id = p_expert_id;

  -- Rapports d'expertise (rdf_reports, auteur = experts.user_id), sur 6 mois
  select
    count(*) filter (where r.status in ('submitted', 'completed', 'validated') and r.created_at >= v_since),
    count(*) filter (where (r.status in ('validated', 'completed') or (r.status = 'submitted' and m.status = 'closed')) and r.created_at >= v_since),
    count(*) filter (where r.rejected_at is not null and r.created_at >= v_since),
    count(*) filter (where r.created_at >= now() - interval '30 days'),
    max(r.created_at)
  into v_reports_submitted, v_reports_validated, v_reports_rejected,
       v_reports_last_30d, v_last_report_at
  from public.rdf_reports r
  join public.experts e on e.user_id = r.created_by
  join public.mandates m on m.id = r.mandate_id
  where e.id = p_expert_id;

  if v_reports_submitted > 0 then
    v_report_validation_rate := (v_reports_validated::numeric / v_reports_submitted::numeric) * 100;
  else
    v_report_validation_rate := 0;
  end if;

  select count(*) into v_mandates_last_30d
  from public.mandate_assignments
  where expert_id = p_expert_id and assigned_at >= (now() - interval '30 days');

  v_last_activity_at := nullif(greatest(
    coalesce((select max(assigned_at) from public.mandate_assignments where expert_id = p_expert_id), '-infinity'::timestamptz),
    coalesce(v_last_report_at, '-infinity'::timestamptz),
    coalesce((select max(created_at) from public.interventions where expert_id = p_expert_id), '-infinity'::timestamptz)
  ), '-infinity'::timestamptz);

  insert into public.expert_kpis (
    expert_id, total_mandates, mandates_in_progress, mandates_completed, mandates_refused,
    redrop_caused, avg_response_time_min, avg_intervention_duration_min, avg_rating,
    reports_submitted, reports_validated, reports_rejected, report_validation_rate,
    mandates_last_30d, reports_last_30d, last_activity_at, last_calculated_at, updated_at
  ) values (
    p_expert_id, v_total_mandates, v_mandates_in_progress, v_mandates_completed, v_mandates_refused,
    v_redrop_caused, v_avg_response_time_min, v_avg_intervention_duration_min, v_avg_rating,
    v_reports_submitted, v_reports_validated, v_reports_rejected, v_report_validation_rate,
    v_mandates_last_30d, v_reports_last_30d, v_last_activity_at, now(), now()
  )
  on conflict (expert_id) do update set
    total_mandates = excluded.total_mandates,
    mandates_in_progress = excluded.mandates_in_progress,
    mandates_completed = excluded.mandates_completed,
    mandates_refused = excluded.mandates_refused,
    redrop_caused = excluded.redrop_caused,
    avg_response_time_min = excluded.avg_response_time_min,
    avg_intervention_duration_min = excluded.avg_intervention_duration_min,
    avg_rating = excluded.avg_rating,
    reports_submitted = excluded.reports_submitted,
    reports_validated = excluded.reports_validated,
    reports_rejected = excluded.reports_rejected,
    report_validation_rate = excluded.report_validation_rate,
    mandates_last_30d = excluded.mandates_last_30d,
    reports_last_30d = excluded.reports_last_30d,
    last_activity_at = excluded.last_activity_at,
    last_calculated_at = now(),
    updated_at = now();
end;
$function$;

-- La fenêtre glisse chaque jour : recalcul nocturne de tous les experts
select cron.unschedule('recalculate_expert_kpis') where exists (select 1 from cron.job where jobname = 'recalculate_expert_kpis');
select cron.schedule('recalculate_expert_kpis', '11 2 * * *', $cron$ select public.recalculate_all_expert_kpis() $cron$);

-- Recalcul immédiat avec la nouvelle fenêtre
select public.recalculate_all_expert_kpis();
