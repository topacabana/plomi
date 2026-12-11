-- Import CSV et export Excel réservés au superviseur (11/12/2026).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(3);
select tests.seed();
select tests.as_postgres();
update public.user_profiles set is_supervisor = false where id = 'b0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_ok($$ select public.mandates_export(null, null, null, null) $$, '42501', null, 'gestionnaire simple : export refusé');
select throws_ok($$ select public.csv_import_commit('{}'::jsonb) $$, '42501', null, 'gestionnaire simple : import refusé');
select throws_ok($$ select public.csv_import_build('{}'::jsonb) $$, '42501', null, 'gestionnaire simple : préparation d''import refusée');
select * from finish();
rollback;
