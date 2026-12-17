-- Lot E : séparation des rôles. Chaque fonction réservée au superviseur est appelée par un
-- gestionnaire simple (non superviseur) et doit être refusée. Complète le test 22.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(42);
select tests.seed();

insert into auth.users (id, email, aud, role)
values ('b0000000-0000-4000-8000-0000000000c4', 'gestionnaire.simple4@test.local', 'authenticated', 'authenticated');
insert into public.user_profiles (id, email, role, organization_id, is_supervisor)
values ('b0000000-0000-4000-8000-0000000000c4', 'gestionnaire.simple4@test.local', 'gestionnaire_assurance',
        'a0000000-0000-4000-8000-000000000001', false)
on conflict (id) do update set role = excluded.role, organization_id = excluded.organization_id, is_supervisor = false;

select tests.as_user('b0000000-0000-4000-8000-0000000000c4');

select throws_like($$ select public.add_experts_to_lists(null::uuid[], null::uuid[]) $$, '%éservé au superviseur%', 'add_experts_to_lists : refusé au gestionnaire simple');
select throws_like($$ select public.csv_import_analyze(null::text, null::text, null::text) $$, '%éservé au superviseur%', 'csv_import_analyze : refusé au gestionnaire simple');
select throws_like($$ select public.csv_import_build(null::jsonb) $$, '%éservé au superviseur%', 'csv_import_build : refusé au gestionnaire simple');
select throws_like($$ select public.csv_import_commit(null::jsonb) $$, '%éservé au superviseur%', 'csv_import_commit : refusé au gestionnaire simple');
select throws_like($$ select public.duplicate_expert_list(null::uuid) $$, '%éservé au superviseur%', 'duplicate_expert_list : refusé au gestionnaire simple');
select throws_like($$ select public.expert_lists_page_data() $$, '%éservé au superviseur%', 'expert_lists_page_data : refusé au gestionnaire simple');
select throws_like($$ select public.insurer_archive(null::uuid) $$, '%éservé au superviseur%', 'insurer_archive : refusé au gestionnaire simple');
select throws_like($$ select public.insurer_delete(null::uuid) $$, '%éservé au superviseur%', 'insurer_delete : refusé au gestionnaire simple');
select throws_like($$ select public.insurer_detail(null::uuid) $$, '%éservé au superviseur%', 'insurer_detail : refusé au gestionnaire simple');
select throws_like($$ select public.insurer_save_form(null::uuid, null::text, null::text, null::text, null::text, null::text, null::text, null::text, null::text, null::text, null::text, null::text) $$, '%éservé au superviseur%', 'insurer_save_form : refusé au gestionnaire simple');
select throws_like($$ select public.insurer_save(null::uuid, null::jsonb) $$, '%éservé au superviseur%', 'insurer_save : refusé au gestionnaire simple');
select throws_like($$ select public.kpi_report(null::date, null::date, null::text, null::uuid[], null::text[]) $$, '%éservé au superviseur%', 'kpi_report : refusé au gestionnaire simple');
select throws_like($$ select public.lift_expert_suspension(null::uuid, null::text) $$, '%éservé au superviseur%', 'lift_expert_suspension : refusé au gestionnaire simple');
select throws_like($$ select public.manager_broadcast(null::text, null::text, null::text, null::uuid[], null::boolean, null::boolean, null::uuid[]) $$, '%éservé au superviseur%', 'manager_broadcast : refusé au gestionnaire simple');
select throws_like($$ select public.manager_detail(null::uuid) $$, '%éservé au superviseur%', 'manager_detail : refusé au gestionnaire simple');
select throws_like($$ select public.mandates_export(null::date, null::date, null::uuid[], null::uuid) $$, '%éservé au superviseur%', 'mandates_export : refusé au gestionnaire simple');
select throws_like($$ select public.plo_contestation_close(null::uuid, null::text, null::text) $$, '%éservé au superviseur%', 'plo_contestation_close : refusé au gestionnaire simple');
select throws_like($$ select public.plo_contestations_list() $$, '%éservé au superviseur%', 'plo_contestations_list : refusé au gestionnaire simple');
select throws_like($$ select public.recruitment_data() $$, '%éservé au superviseur%', 'recruitment_data : refusé au gestionnaire simple');
select throws_like($$ select public.recruitment_expert_stats(null::uuid, null::date, null::date, null::text) $$, '%éservé au superviseur%', 'recruitment_expert_stats : refusé au gestionnaire simple');
select throws_like($$ select public.recruitment_fiche(null::uuid) $$, '%éservé au superviseur%', 'recruitment_fiche : refusé au gestionnaire simple');
select throws_like($$ select public.resume_mandate(null::uuid, null::text, null::text) $$, '%éservé au superviseur%', 'resume_mandate : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_beneficiary_erase(null::uuid, null::text, null::uuid) $$, '%éservé au superviseur%', 'rgpd_beneficiary_erase : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_beneficiary_export(null::uuid, null::uuid) $$, '%éservé au superviseur%', 'rgpd_beneficiary_export : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_request_add(null::text, null::text, null::text, null::date, null::uuid) $$, '%éservé au superviseur%', 'rgpd_request_add : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_request_close(null::uuid, null::text, null::text) $$, '%éservé au superviseur%', 'rgpd_request_close : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_requests_list() $$, '%éservé au superviseur%', 'rgpd_requests_list : refusé au gestionnaire simple');
select throws_like($$ select public.rgpd_search(null::text) $$, '%éservé au superviseur%', 'rgpd_search : refusé au gestionnaire simple');
select throws_like($$ select public.save_expert_list(null::uuid, null::text, null::uuid[], null::boolean) $$, '%éservé au superviseur%', 'save_expert_list : refusé au gestionnaire simple');
select throws_like($$ select public.save_plo_strategy(null::uuid, null::text, null::integer, null::integer, null::integer, null::integer) $$, '%éservé au superviseur%', 'save_plo_strategy : refusé au gestionnaire simple');
select throws_like($$ select public.super_archive_status() $$, '%éservé au superviseur%', 'super_archive_status : refusé au gestionnaire simple');
select throws_like($$ select public.supervision_dashboard() $$, '%éservé au superviseur%', 'supervision_dashboard : refusé au gestionnaire simple');
select throws_like($$ select public.supervisor_archive_mandates(null::timestamp with time zone, null::boolean) $$, '%éservé au superviseur%', 'supervisor_archive_mandates : refusé au gestionnaire simple');
select throws_like($$ select public.supervisor_delete_expert(null::uuid, null::text) $$, '%éservé au superviseur%', 'supervisor_delete_expert : refusé au gestionnaire simple');
select throws_like($$ select public.supervisor_remove_manager(null::uuid) $$, '%éservé au superviseur%', 'supervisor_remove_manager : refusé au gestionnaire simple');
select throws_like($$ select public.supervisor_reset_stats() $$, '%éservé au superviseur%', 'supervisor_reset_stats : refusé au gestionnaire simple');
select throws_like($$ select public.supervisor_save_manager(null::uuid, null::text, null::text, null::text, null::boolean) $$, '%éservé au superviseur%', 'supervisor_save_manager : refusé au gestionnaire simple');
select throws_like($$ select public.suspend_expert(null::uuid, null::text, null::uuid) $$, '%éservé au superviseur%', 'suspend_expert : refusé au gestionnaire simple');
select throws_like($$ select public.toggle_kpi_favorite(null::text) $$, '%éservé au superviseur%', 'toggle_kpi_favorite : refusé au gestionnaire simple');

-- Fonctions qui ne lèvent pas d'erreur mais ne renvoient rien au gestionnaire simple
select is(public.danger_mandates_list(), '[]'::jsonb, 'danger_mandates_list : vide pour le gestionnaire simple');
select is(public.coverage_bundle()->'coverage', 'null'::jsonb, 'coverage_bundle : pas de couverture pour le gestionnaire simple');
select is(public.manager_reassign_mandate(null, null, null)->>'ok', 'false', 'manager_reassign_mandate : refusé au gestionnaire simple');

select tests.as_postgres();
select * from finish();
rollback;
