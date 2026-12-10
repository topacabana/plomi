-- Règles du 10/12/2026 :
--   l'expert s'engage au clic « Commencer le rapport » (accueil, avant le code de présence) ;
--   une fois engagé, le gestionnaire ne peut plus retirer l'attribution et un abandon suspend l'expert ;
--   la suspension remet en Liste de drop ses autres mandats attribués non engagés.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(9);
select tests.seed();

-- Deux mandats attribués au même expert
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"},
                                       {"mandate_id":"e0000000-0000-4000-8000-000000000002","expert_id":"c0000000-0000-4000-8000-000000000001"}]');

-- L'expert clique « Commencer le rapport » sur le premier : engagé, toujours au statut attribué
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_engage_mandate('e0000000-0000-4000-8000-000000000001') $$,
  'l''expert s''engage sur le mandat');
select tests.as_postgres();
select ok((select engaged_at is not null and status::text = 'assigned' and started_at is null
             from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'),
  'engagé : date posée, mandat toujours attribué, rapport pas encore démarré');
delete from public.mandate_locks;

-- Le gestionnaire ne peut plus retirer ni réattribuer le mandat engagé
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_like($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'drop_pending', null, 'Retrait') $$,
  'Rapport commencé par l''expert%', 'engagé : retrait refusé au gestionnaire');
select throws_like($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'assigned', 'c0000000-0000-4000-8000-000000000002', 'Réattribution') $$,
  'Rapport commencé par l''expert%', 'engagé : réattribution à un autre expert refusée');

-- Abandon après l'engagement : suspension, et l'autre mandat (non engagé) revient en Liste de drop
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_abandon_mandate('e0000000-0000-4000-8000-000000000001', 'Empêchement') $$,
  'l''expert abandonne après s''être engagé');
select tests.as_postgres();
select is((select status_experts::text from public.experts where id = 'c0000000-0000-4000-8000-000000000001'), 'suspendu',
  'abandon après engagement : expert suspendu');
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000002'), 'drop_pending',
  'suspension : l''autre mandat attribué revient en Liste de drop');
select is((select assigned_expert_id from public.mandates where id = 'e0000000-0000-4000-8000-000000000002'), null::uuid,
  'suspension : l''autre mandat n''est plus attribué à l''expert');
select is((select engaged_at from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), null::timestamptz,
  'mandat abandonné : engagement remis à zéro');

select * from finish();
rollback;
