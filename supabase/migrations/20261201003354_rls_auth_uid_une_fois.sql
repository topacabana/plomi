-- O2 (audit d'optimisation du 01/12/2026) : 18 règles RLS évaluaient auth.uid() à chaque ligne.
-- (select auth.uid()) est calculé une seule fois par requête. Logique des règles inchangée.

alter policy "expert read own logs" on public.activity_logs
  using (is_expert() AND (user_id = (select auth.uid())));
alter policy "expert insert own documents" on public.documents
  with check (uploaded_by_user_id = (select auth.uid()));
alter policy "expert read own documents" on public.documents
  using (is_expert() AND ((EXISTS ( SELECT 1 FROM rdf_reports r WHERE ((r.id = documents.report_id) AND (r.created_by = (select auth.uid()))))) OR (EXISTS ( SELECT 1 FROM ((mandates m JOIN mandate_assignments ma ON ((ma.mandate_id = m.id))) JOIN experts e ON ((e.id = ma.expert_id))) WHERE ((m.id = documents.mandate_id) AND (e.user_id = (select auth.uid())) AND (ma.status = ANY (ARRAY['pending'::assignment_status, 'accepted'::assignment_status])))))));
alter policy "insurance insert own documents" on public.documents
  with check ((uploaded_by_user_id = (select auth.uid())) AND is_manager());
alter policy "expert read own profile assignments" on public.expert_profile_assignments
  using (is_expert() AND (EXISTS ( SELECT 1 FROM experts e WHERE ((e.id = expert_profile_assignments.expert_id) AND (e.user_id = (select auth.uid()))))));
alter policy "expert read own expert record" on public.experts
  using (user_id = (select auth.uid()));
alter policy "expert update own expert record" on public.experts
  using (user_id = (select auth.uid()));
alter policy "expert read own interventions" on public.interventions
  using (is_expert() AND (EXISTS ( SELECT 1 FROM experts e WHERE ((e.id = interventions.expert_id) AND (e.user_id = (select auth.uid()))))));
alter policy "expert update own interventions" on public.interventions
  using (is_expert() AND (EXISTS ( SELECT 1 FROM experts e WHERE ((e.id = interventions.expert_id) AND (e.user_id = (select auth.uid()))))));
alter policy "kpi_favorites : les miens" on public.kpi_favorites
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
alter policy "expert read own assignments" on public.mandate_assignments
  using (is_expert() AND (EXISTS ( SELECT 1 FROM experts e WHERE ((e.id = mandate_assignments.expert_id) AND (e.user_id = (select auth.uid()))))));
alter policy "expert update own assignments" on public.mandate_assignments
  using (is_expert() AND (EXISTS ( SELECT 1 FROM experts e WHERE ((e.id = mandate_assignments.expert_id) AND (e.user_id = (select auth.uid()))))));
alter policy "read own notifications" on public.notifications
  using (user_id = (select auth.uid()));
alter policy "update own notifications" on public.notifications
  using (user_id = (select auth.uid()));
alter policy "expert : pièces de ses rapports" on public.rdf_report_rooms
  using (is_expert() AND (EXISTS ( SELECT 1 FROM rdf_reports r WHERE ((r.id = rdf_report_rooms.report_id) AND (r.created_by = (select auth.uid()))))));
alter policy "expert : ses rapports" on public.rdf_reports
  using (is_expert() AND (created_by = (select auth.uid())));
alter policy "read own profile" on public.user_profiles
  using (id = (select auth.uid()));
alter policy "update own profile" on public.user_profiles
  using (id = (select auth.uid()));
