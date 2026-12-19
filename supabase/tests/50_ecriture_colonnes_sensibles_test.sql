-- 19/12/2026 : faille d'élévation de privilèges.
-- Un utilisateur connecté ne peut plus écrire directement (API REST) dans user_profiles, experts,
-- mandate_assignments, interventions et notifications ; les écritures passent par les fonctions.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(16);
select tests.seed();

-- ---------- Droits ----------
select is(
  (select count(*)::int
     from unnest(array['user_profiles', 'experts', 'mandate_assignments', 'interventions', 'notifications']) t,
          unnest(array['anon', 'authenticated']) r,
          unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) p
    where has_table_privilege(r, 'public.' || t, p)),
  0, 'anon et authenticated : aucune écriture sur les cinq tables sensibles');

select is(
  (select count(*)::int from information_schema.column_privileges
    where table_schema = 'public'
      and table_name in ('user_profiles', 'experts', 'mandate_assignments', 'interventions', 'notifications')
      and grantee in ('anon', 'authenticated') and privilege_type in ('INSERT', 'UPDATE')),
  0, 'aucun droit d''écriture par colonne non plus');

select ok(not has_column_privilege('authenticated', 'public.user_profiles', 'role', 'UPDATE'), 'user_profiles.role non modifiable');
select ok(not has_column_privilege('authenticated', 'public.user_profiles', 'is_supervisor', 'UPDATE'), 'user_profiles.is_supervisor non modifiable');
select ok(not has_column_privilege('authenticated', 'public.user_profiles', 'organization_id', 'UPDATE'), 'user_profiles.organization_id non modifiable');
select ok(not has_column_privilege('authenticated', 'public.experts', 'status_experts', 'UPDATE'), 'experts.status_experts non modifiable');
select ok(not has_column_privilege('authenticated', 'public.mandate_assignments', 'mandate_id', 'UPDATE'), 'mandate_assignments.mandate_id non modifiable');
select ok(has_table_privilege('authenticated', 'public.user_profiles', 'SELECT'), 'la lecture reste permise (filtrée par la RLS)');

-- ---------- Comportement : Sophie, experte, tente de s'élever ----------
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_ok($$ update public.user_profiles set role = 'gestionnaire_assurance', is_supervisor = true
                     where id = 'b0000000-0000-4000-8000-000000000003' $$,
  '42501', null, 'une experte ne peut pas se déclarer gestionnaire superviseur');
select throws_ok($$ update public.experts set rating = 5, suspended_at = null
                     where user_id = 'b0000000-0000-4000-8000-000000000003' $$,
  '42501', null, 'une experte ne peut pas modifier sa note ni sa suspension');
select throws_ok($$ update public.mandate_assignments set mandate_id = 'e0000000-0000-4000-8000-000000000002' $$,
  '42501', null, 'une experte ne peut pas rattacher une affectation à un autre mandat');
select throws_ok($$ update public.notifications set is_read = true $$,
  '42501', null, 'notifications : plus d''écriture directe');
select is((select count(*)::int from public.user_profiles where id = 'b0000000-0000-4000-8000-000000000003'),
  1, 'Sophie lit toujours son profil');

-- ---------- Non-régression : les écritures passent par les fonctions ----------
select lives_ok($$ select public.expert_update_profile('{"city":"Versailles","postal_code":"78000"}') $$,
  'profil expert : modification par la fonction');
select lives_ok($$ select public.mark_all_notifications_read() $$, 'notifications : marquées lues par la fonction');

select tests.as_postgres();
select is((select role || '/' || is_supervisor::text from public.user_profiles where id = 'b0000000-0000-4000-8000-000000000003'),
  'expert/false', 'le rôle de Sophie est inchangé');

select * from finish();
rollback;
