-- Refus et abandon par l'expert (règles du 08/12/2026) :
--   avant « Commencer le rapport » : refus avec justification, SANS suspension, mandat remis en drop ;
--   après : abandon = suspension jusqu'à régularisation ; le gestionnaire ne peut plus retirer l'attribution.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(9);
select tests.seed();

-- 1. Refus avant le début du rapport
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"}]');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_ok($$ select public.expert_abandon_mandate('e0000000-0000-4000-8000-000000000001', '  ') $$,
  'La justification est obligatoire', 'justification obligatoire');
select lives_ok($$ select public.expert_abandon_mandate('e0000000-0000-4000-8000-000000000001', 'Blessé ce matin') $$,
  'l''expert refuse le mandat avant de commencer');
select ok(not has_function_privilege('authenticated', 'public.expert_abandon_internal(uuid,text,text)', 'execute'),
  'la fonction interne n''est pas appelable directement');
select tests.as_postgres();
select is((select status_experts::text from public.experts where id = 'c0000000-0000-4000-8000-000000000001'), 'connecte',
  'refus avant le début : expert non suspendu');
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'drop_pending',
  'refus avant le début : mandat remis en drop');

-- 2. Nouvelle attribution, l'expert commence le rapport : le gestionnaire ne peut plus retirer l'attribution
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"}]');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'in_progress');
select tests.as_postgres();
delete from public.mandate_locks where mandate_id = 'e0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_like($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'drop_pending', null, 'Erreur') $$,
  'Rapport commencé par l''expert%', 'rapport commencé : le gestionnaire ne peut plus retirer l''attribution');

-- 3. Abandon après le début : suspension
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_abandon_mandate('e0000000-0000-4000-8000-000000000001', 'Empêchement') $$,
  'l''expert abandonne après avoir commencé');
select tests.as_postgres();
select is((select status_experts::text from public.experts where id = 'c0000000-0000-4000-8000-000000000001'), 'suspendu',
  'abandon après le début : expert suspendu');
select ok((select suspension_reason from public.experts where id = 'c0000000-0000-4000-8000-000000000001') like 'Mandat abandonné après prise en charge%',
  'motif de suspension tracé');

select * from finish();
rollback;
