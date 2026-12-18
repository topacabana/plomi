-- Cloisonnement : trois compléments trouvés par le contrôle table par table du 18/12/2026.
-- (test pgTAP 46 : un gestionnaire d'une autre organisation lit chaque table et ne doit rien voir de l'organisation A)
--
-- 1. expert_performance_logs : tout gestionnaire, de n'importe quelle organisation, lisait le journal de
--    performance de tous les experts (événements, mandats, motifs). Désormais : l'expert voit ses lignes ;
--    un gestionnaire voit les lignes des mandats de son organisation, et celles sans mandat des experts de sa base.
-- 2. mandate_locks : tout compte connecté, expert compris, voyait qui verrouille quel mandat dans toutes les
--    organisations. Désormais : un gestionnaire voit les verrous des mandats de son organisation
--    (la vue mandate_lock_status de l'application gestionnaire continue de fonctionner).
-- 3. vw_expert_kpis_dashboard (vue non utilisée par les applications) : tout gestionnaire y lisait les
--    indicateurs de tous les experts de la plateforme. Désormais : les experts de sa base seulement.
-- Et, par hygiène : 5 fonctions de déclencheur n'ont plus le droit EXECUTE pour les rôles anon et authenticated
-- (un déclencheur ne s'appelle pas en RPC ; l'alerte « anon_security_definer_function_executable » disparaît).
-- Les fonctions de l'application sont SECURITY DEFINER : elles ne passent pas par ces règles et ne changent pas.

drop policy if exists "Authenticated users can view logs" on public.expert_performance_logs;
create policy "Authenticated users can view logs" on public.expert_performance_logs
  for select to authenticated
  using (
    expert_id = public.current_expert_id()
    or (public.is_manager() and (
          exists (select 1 from public.mandates m
                   where m.id = expert_performance_logs.mandate_id
                     and m.insurance_org_id = public.current_user_organization_id())
          or (expert_performance_logs.mandate_id is null and public.in_my_base(expert_performance_logs.expert_id))))
  );

drop policy if exists "read locks" on public.mandate_locks;
create policy "read locks" on public.mandate_locks
  for select to authenticated
  using (
    public.is_manager()
    and exists (select 1 from public.mandates m
                 where m.id = mandate_locks.mandate_id
                   and m.insurance_org_id = public.current_user_organization_id())
  );

create or replace view public.vw_expert_kpis_dashboard as
 SELECT e.id AS expert_id,
    ((up.first_name || ' '::text) || up.last_name) AS expert_name,
    e.company_name,
    e.status_experts AS expert_status,
    k.total_mandates,
    k.mandates_in_progress,
    k.mandates_completed,
    k.mandates_refused,
    k.redrop_caused,
    round((k.avg_response_time_min)::numeric, 2) AS avg_response_time_min,
    round((k.avg_intervention_duration_min)::numeric, 2) AS avg_intervention_duration_min,
    round((k.avg_rating)::numeric, 2) AS avg_rating,
    k.reports_submitted,
    k.reports_validated,
    k.reports_rejected,
    round((k.report_validation_rate)::numeric, 2) AS report_validation_rate,
    k.mandates_last_30d,
    k.reports_last_30d,
    k.last_activity_at,
    k.last_calculated_at,
        CASE
            WHEN (k.total_mandates > 0) THEN round((((k.mandates_completed)::numeric / (k.total_mandates)::numeric) * (100)::numeric), 2)
            ELSE (0)::numeric
        END AS completion_rate,
        CASE
            WHEN (k.total_mandates > 0) THEN round((((k.mandates_refused)::numeric / (k.total_mandates)::numeric) * (100)::numeric), 2)
            ELSE (0)::numeric
        END AS refusal_rate
   FROM ((expert_kpis k
     JOIN experts e ON ((e.id = k.expert_id)))
     JOIN user_profiles up ON ((up.id = e.user_id)))
  WHERE ((auth.role() = 'service_role'::text) OR (is_manager() AND in_my_base(e.id)) OR (e.user_id = auth.uid()))
  ORDER BY k.total_mandates DESC;

revoke execute on function public.trg_beneficiary_emails() from public, anon, authenticated;
revoke execute on function public.trg_notify_expert_assignment() from public, anon, authenticated;
revoke execute on function public.trg_notify_expert_own_suspension() from public, anon, authenticated;
revoke execute on function public.trg_notify_experts_targeted_drop() from public, anon, authenticated;
revoke execute on function public.trg_redrop_autolaunch() from public, anon, authenticated;
-- Deux autres fonctions internes encore appelables par un compte connecté en production (déclencheur et déclencheur d'événement)
revoke execute on function public.sync_user_email() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
