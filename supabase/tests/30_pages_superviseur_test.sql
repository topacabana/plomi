-- Pages réservées au superviseur (11/12/2026) : un gestionnaire simple est refusé.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(4);
select tests.seed();
select tests.as_postgres();
update public.user_profiles set is_supervisor = false where id = 'b0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_ok($$ select public.recruitment_data() $$, '42501', null, 'gestionnaire simple : recrutement refusé');
select throws_ok($$ select public.expert_lists_page_data() $$, '42501', null, 'gestionnaire simple : teams d''experts refusées');
select throws_ok($$ select public.insurer_detail(gen_random_uuid()) $$, '42501', null, 'gestionnaire simple : fiche assureur refusée');
select tests.as_postgres();
update public.user_profiles set is_supervisor = true where id = 'b0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.expert_lists_page_data() $$, 'superviseur : teams d''experts accessibles');
select * from finish();
rollback;
