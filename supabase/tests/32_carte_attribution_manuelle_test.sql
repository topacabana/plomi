-- Attribution manuelle : coordonnées renvoyées pour la carte du récapitulatif (11/12/2026).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(1);
select tests.seed();
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select ok(
  coalesce((select bool_and(m ? 'latitude' and m ? 'longitude')
              from jsonb_array_elements(public.manual_assignment_data(null)->'mandates') m), true),
  'chaque mandat porte ses coordonnées');
select * from finish();
rollback;
