-- Écoconception du 11/12/2026 : le gestionnaire simple ne reçoit plus les indicateurs
-- 30 jours, la tendance 14 jours ni la couverture ; le superviseur garde tout.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(6);
select tests.seed();
update public.user_profiles set is_supervisor = false where id = 'b0000000-0000-4000-8000-000000000001';

-- Gestionnaire simple
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select ok(not ((public.dashboard_bundle()->'dashboard') ? 'kpi'), 'gestionnaire : pas d''indicateurs 30 jours');
select ok(not ((public.dashboard_bundle()->'dashboard') ? 'trend'), 'gestionnaire : pas de tendance 14 jours');
select ok(public.coverage_bundle()->'coverage' = 'null'::jsonb, 'gestionnaire : pas de couverture');
select ok((public.dashboard_bundle()->'dashboard') ? 'counts', 'gestionnaire : garde les compteurs');

-- Superviseur
select tests.as_postgres();
update public.user_profiles set is_supervisor = true where id = 'b0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select ok((public.dashboard_bundle()->'dashboard') ? 'kpi', 'superviseur : indicateurs 30 jours présents');
select ok((public.dashboard_bundle()->'dashboard') ? 'trend', 'superviseur : tendance 14 jours présente');

select * from finish();
rollback;
