-- O4 (audit d'optimisation du 01/12/2026) : index des 26 clés étrangères qui n'en avaient pas.
-- Accélère les jointures, les filtres par expert / organisation et les suppressions en cascade.

create index if not exists experts_cgu_version_fk_idx on public.experts (cgu_version);
create index if not exists mandates_assigned_expert_id_fk_idx on public.mandates (assigned_expert_id);
create index if not exists mandates_dropped_by_fk_idx on public.mandates (dropped_by);
create index if not exists mandate_assignments_assigned_by_user_id_fk_idx on public.mandate_assignments (assigned_by_user_id);
create index if not exists mandate_assignments_list_id_fk_idx on public.mandate_assignments (list_id);
create index if not exists documents_uploaded_by_user_id_fk_idx on public.documents (uploaded_by_user_id);
create index if not exists investigation_reports_created_by_user_id_fk_idx on public.investigation_reports (created_by_user_id);
create index if not exists expert_profile_assignments_assigned_by_user_id_fk_idx on public.expert_profile_assignments (assigned_by_user_id);
create index if not exists expert_performance_logs_mandate_id_fk_idx on public.expert_performance_logs (mandate_id);
create index if not exists rdf_reports_validated_by_user_id_fk_idx on public.rdf_reports (validated_by_user_id);
create index if not exists expert_lists_created_by_user_id_fk_idx on public.expert_lists (created_by_user_id);
create index if not exists expert_list_members_added_by_user_id_fk_idx on public.expert_list_members (added_by_user_id);
create index if not exists plo_strategies_organization_id_fk_idx on public.plo_strategies (organization_id);
create index if not exists org_experts_added_by_fk_idx on public.org_experts (added_by);
create index if not exists expert_fiche_locks_organization_id_fk_idx on public.expert_fiche_locks (organization_id);
create index if not exists expert_fiche_locks_user_id_fk_idx on public.expert_fiche_locks (user_id);
create index if not exists report_media_duplicated_from_fk_idx on public.report_media (duplicated_from);
create index if not exists report_media_expert_id_fk_idx on public.report_media (expert_id);
create index if not exists plo_decisions_decided_by_fk_idx on public.plo_decisions (decided_by);
create index if not exists plo_decisions_organization_id_fk_idx on public.plo_decisions (organization_id);
create index if not exists plo_contestations_decision_id_fk_idx on public.plo_contestations (decision_id);
create index if not exists plo_contestations_expert_id_fk_idx on public.plo_contestations (expert_id);
create index if not exists plo_contestations_handled_by_fk_idx on public.plo_contestations (handled_by);
create index if not exists plo_contestations_organization_id_fk_idx on public.plo_contestations (organization_id);
create index if not exists destructive_consents_expert_id_fk_idx on public.destructive_consents (expert_id);
create index if not exists presence_verifications_expert_id_fk_idx on public.presence_verifications (expert_id);
