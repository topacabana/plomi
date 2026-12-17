-- Page client « Compléter mon dossier » (17/12/2026) : completion_get renvoie les logos, et rien n'est ouvert aux clients.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(6);
select tests.seed();
select tests.as_postgres();

update public.organizations set logo_url = 'https://exemple.test/org.png' where id = 'a0000000-0000-4000-8000-000000000001';
update public.mandates set requester_logo_url = 'https://exemple.test/donneur.png' where id = 'e0000000-0000-4000-8000-000000000001';
insert into public.mandate_completion_tokens (mandate_id, token_hash)
values ('e0000000-0000-4000-8000-000000000001', encode(digest('jeton-de-test-logos-0123456789', 'sha256'), 'hex'));

select is(public.completion_get('jeton-de-test-logos-0123456789')->>'ok', 'true', 'jeton valide : dossier lu');
select is(public.completion_get('jeton-de-test-logos-0123456789')->>'organization_logo', 'https://exemple.test/org.png',
  'logo de la structure de gestion renvoyé');
select ok(public.completion_get('jeton-de-test-logos-0123456789')->>'insurer_logo' is not null,
  'logo de l''assureur (ou du donneur d''ordre) renvoyé');
select is(public.completion_get('mauvais-jeton-0123456789012345')->>'error', 'Lien invalide', 'mauvais jeton refusé, sans logo');
select ok(not has_function_privilege('anon', 'public.completion_get(text)', 'execute'), 'anon ne peut pas appeler completion_get');
select ok(not has_function_privilege('authenticated', 'public.completion_get(text)', 'execute'), 'authenticated ne peut pas appeler completion_get');

select * from finish();
rollback;
