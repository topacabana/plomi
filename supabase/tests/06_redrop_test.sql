-- Redrop = rapport refusé (règle du 07/12/2026) : recours du gestionnaire sur un mandat en attente de rapport,
-- justification obligatoire ; jamais sur un mandat non diffusé, attribué ou en cours ; le statut « redrop »
-- est réservé aux mandats -R créés par ce recours.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(4);
select tests.seed();
select tests.as_user('b0000000-0000-4000-8000-000000000001');

select is((public.manager_redrop_mandate('e0000000-0000-4000-8000-000000000001', '  '))->>'error',
  'Saisissez la justification du redrop.', 'le redrop exige une justification');
select is((public.manager_redrop_mandate('e0000000-0000-4000-8000-000000000001', 'Rapport incomplet', 'drop'))->>'error',
  'Le redrop se fait uniquement sur un mandat en attente de rapport (rapport reçu, pas encore validé).',
  'pas de redrop sans rapport reçu (mandat en attente de diffusion)');
select throws_like($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'redrop') $$,
  'Le redrop se fait depuis la fiche%', 'une simple diffusion ne peut pas passer en redrop');

select tests.as_postgres();
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'),
  'drop_pending', 'le mandat refusé au redrop reste en attente de diffusion');

select * from finish();
rollback;
