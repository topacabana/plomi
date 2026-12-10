-- Règle du 10/12/2026 : la suspension bloque l'expert sur tous ses mandats jusqu'à la levée.
--   mandat engagé : reste attribué mais inaccessible ; mandat non engagé : revient en Liste de drop ;
--   après la levée, l'expert reprend le mandat engagé.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(6);
select tests.seed();
update public.user_profiles set is_supervisor = true where id = 'b0000000-0000-4000-8000-000000000001';

select tests.as_user('b0000000-0000-4000-8000-000000000001');
select public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"},
                                       {"mandate_id":"e0000000-0000-4000-8000-000000000002","expert_id":"c0000000-0000-4000-8000-000000000001"}]');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select public.expert_engage_mandate('e0000000-0000-4000-8000-000000000001');
select tests.as_postgres();
delete from public.mandate_locks;

-- Suspension manuelle par le superviseur
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.suspend_expert('c0000000-0000-4000-8000-000000000001', 'Contrôle qualité') $$,
  'le superviseur suspend l''expert');
select tests.as_postgres();
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'assigned',
  'mandat engagé : reste attribué à l''expert');
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000002'), 'drop_pending',
  'mandat non engagé : revient en Liste de drop');

-- L'expert suspendu ne peut plus ouvrir son mandat
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_like($$ select public.expert_launch_data('e0000000-0000-4000-8000-000000000001') $$,
  'Compte suspendu%', 'expert suspendu : mandat engagé bloqué');

-- Levée de la suspension : il reprend son mandat
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.lift_expert_suspension('c0000000-0000-4000-8000-000000000001', 'Vu avec l''expert') $$,
  'le gestionnaire lève la suspension');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_launch_data('e0000000-0000-4000-8000-000000000001') $$,
  'après la levée : l''expert reprend son mandat');

select * from finish();
rollback;
