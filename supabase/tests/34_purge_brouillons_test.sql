-- Purge des brouillons (15/12/2026) : avertissement à 12 jours, suppression à 15 jours, rien d'autre n'est touché.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(11);
select tests.seed();
select tests.as_postgres();

-- On fige les dates de modification (le déclencheur remettrait updated_at à maintenant)
alter table public.mandates disable trigger trg_mandates_updated_at;

-- e..04 : brouillon inchangé depuis 13 jours (à avertir)
update public.mandates set updated_at = now() - interval '13 days' where id = 'e0000000-0000-4000-8000-000000000004';

-- e..05 : brouillon inchangé depuis 16 jours (à supprimer)
insert into public.mandates (id, reference, insurance_org_id, created_by_user_id, beneficiary_id, mandate_type, address_line_1, postal_code, city, status, latitude, longitude)
values ('e0000000-0000-4000-8000-000000000005', 'TEST-DRAFT-VIEUX', 'a0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
        'd0000000-0000-4000-8000-000000000001', 'rdf', '5 rue du Test', '78310', 'Coignières', 'draft', 48.75, 1.92);
update public.mandates set updated_at = now() - interval '16 days' where id = 'e0000000-0000-4000-8000-000000000005';

-- e..01 : mandat en liste de drop, vieux de 30 jours (ne doit pas bouger)
update public.mandates set updated_at = now() - interval '30 days' where id = 'e0000000-0000-4000-8000-000000000001';

select has_function('public', 'purge_old_drafts', array['boolean'], 'purge_old_drafts existe');

select is(public.purge_old_drafts(true), '{"dry_run": true, "warned": 1, "deleted": 1}'::jsonb,
  'simulation : 1 brouillon à avertir, 1 à supprimer');

select is(public.purge_old_drafts(false), '{"dry_run": false, "warned": 1, "deleted": 1}'::jsonb,
  'exécution : 1 avertissement, 1 suppression');

select ok(exists(select 1 from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'),
  'brouillon de 13 jours conservé');
select ok(not exists(select 1 from public.mandates where id = 'e0000000-0000-4000-8000-000000000005'),
  'brouillon de 16 jours supprimé');
select ok(exists(select 1 from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'),
  'mandat non brouillon jamais supprimé, même ancien');

select is((select count(*)::int from public.notifications
            where mandate_id = 'e0000000-0000-4000-8000-000000000004' and entity_type = 'mandate_draft_purge'
              and user_id = 'b0000000-0000-4000-8000-000000000001'), 1,
  'avertissement J-3 envoyé au créateur');

select is((public.purge_old_drafts(false))->>'warned', '0', 'pas de second avertissement tant que le brouillon n''a pas changé');

select ok(exists(select 1 from public.notifications
                  where user_id = 'b0000000-0000-4000-8000-000000000001' and entity_type = 'mandate_draft_purged'
                    and body like '%TEST-DRAFT-VIEUX%'),
  'avis de suppression au créateur');

alter table public.mandates enable trigger trg_mandates_updated_at;

select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_ok($$ select public.purge_old_drafts(false) $$, '42501', null, 'un gestionnaire ne peut pas lancer la purge');
select tests.as_postgres();

select ok(exists(select 1 from cron.job where jobname = 'purge_old_drafts' and schedule = '13 3 * * *'),
  'tâche nocturne planifiée');

select * from finish();
rollback;
