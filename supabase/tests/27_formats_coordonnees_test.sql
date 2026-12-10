-- Formats des coordonnées (11/12/2026) : nettoyage puis contrôle, côté base.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(14);
select tests.seed();
select tests.as_postgres();

-- Fonctions utilitaires
select is(public.normalize_phone(' 06 12.34-56 78 '), '0612345678', 'téléphone : espaces, points et tirets retirés');
select is(public.normalize_phone('0033612345678'), '+33612345678', 'téléphone : 0033 devient +33');
select ok(public.is_valid_phone('+32470123456'), 'téléphone étranger accepté');
select ok(not public.is_valid_phone('12345'), 'téléphone trop court refusé');
select ok(public.is_valid_email(null), 'e-mail vide accepté');
select ok(not public.is_valid_email('pas-un-email'), 'e-mail sans @ refusé');

-- Bénéficiaire
select lives_ok($$ insert into public.beneficiaries (organization_id, first_name, last_name, mobile_phone, email)
  select organization_id, 'Test', 'Format', '06 12 34 56 78', ' Test@Exemple.FR ' from public.beneficiaries limit 1 $$,
  'bénéficiaire avec téléphone mis en forme : accepté');
select is((select mobile_phone || '|' || email from public.beneficiaries where last_name = 'Format'),
  '0612345678|test@exemple.fr', 'téléphone et e-mail enregistrés nettoyés');
select throws_ok($$ update public.beneficiaries set mobile_phone = 'abc' where last_name = 'Format' $$,
  '23514', null, 'téléphone invalide refusé');
select throws_ok($$ update public.beneficiaries set email = 'test@' where last_name = 'Format' $$,
  '23514', null, 'e-mail invalide refusé');
select lives_ok($$ update public.beneficiaries set mobile_phone = null, email = null where last_name = 'Format' $$,
  'anonymisation (mise à null) acceptée');

-- Mandat
select throws_ok($$ update public.mandates set postal_code = '9212' where id = 'e0000000-0000-4000-8000-000000000001' $$,
  '23514', null, 'code postal à 4 chiffres refusé');
select lives_ok($$ update public.mandates set postal_code = '92 120' where id = 'e0000000-0000-4000-8000-000000000001' $$,
  'code postal avec espace accepté');

-- Import CSV : l'erreur apparaît dès la prévisualisation
select ok('Téléphone 1 invalide' = any(public.csv_import_row_errors(
  '{"beneficiary":{"mobile_phone":"12"},"postal_code":"92120"}'::jsonb)), 'import CSV : téléphone invalide signalé');

select * from finish();
rollback;
