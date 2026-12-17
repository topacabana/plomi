-- Lot H : client, imports, redrop automatique et PLO.
--   Page client (3 créneaux, contrôles, champs complétés, rappel), demande de complétion,
--   traces d'import et envoi groupé, sélection PLO et contestation, lancement automatique du redrop.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(43);
select tests.seed();
update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';

-- Créneaux de test : après-demain, heure de Paris
create temp table s as select
  ((current_date + 2)::timestamp + time '10:00') at time zone 'Europe/Paris' as s1,
  ((current_date + 2)::timestamp + time '14:00') at time zone 'Europe/Paris' as s2,
  ((current_date + 3)::timestamp + time '09:00') at time zone 'Europe/Paris' as s3,
  ((current_date + 3)::timestamp + time '21:00') at time zone 'Europe/Paris' as s_soir;
grant select on s to authenticated;

-- ---------- Page client : créneaux ----------
insert into public.mandate_completion_tokens (mandate_id, token_hash, created_at)
values ('e0000000-0000-4000-8000-000000000004', encode(digest('jeton-lot-h-creneaux-000000000001', 'sha256'), 'hex'), now() - interval '1 hour'),
       ('e0000000-0000-4000-8000-000000000002', encode(digest('jeton-lot-h-rappel-0000000000002', 'sha256'), 'hex'), now() - interval '1 hour');

select ok(public.mandate_completion_missing('e0000000-0000-4000-8000-000000000004') ?& array['email', 'floor'],
  'champs à compléter : e-mail et étage vides');
select is(public.completion_submit('mauvais-jeton', '{}')->>'error', 'Lien invalide', 'client : jeton inconnu refusé');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(s1, s2) from s)))->>'error', 'Proposez 3 créneaux', 'client : 3 créneaux obligatoires');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(s1, s1, s2) from s)))->>'error', 'Les 3 créneaux doivent être différents', 'client : créneaux distincts');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(s1, s2, s_soir) from s)))->>'error', 'Les créneaux doivent être entre 7 h et 20 h', 'client : entre 7 h et 20 h');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(now() + interval '1 hour', s1, s2) from s)))->>'error',
  'Chaque créneau doit être au moins 12 heures à l''avance', 'client : au moins 12 h à l''avance');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(s1, s2, s3) from s), 'fields', '{"email":"Jeanne@Exemple.fr","floor":"2"}'::jsonb))->>'ok',
  'true', 'client : 3 créneaux valides enregistrés');
select is((select completion_status from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), 'complete',
  'client : le mandat devient complet');
select is((select slot_3_at from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), (select s3 from s),
  'client : créneaux rangés dans l''ordre');
select is((select email from public.beneficiaries where id = 'd0000000-0000-4000-8000-000000000001'), 'jeanne@exemple.fr',
  'client : e-mail complété');
select is((select floor::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), '2', 'client : étage complété');
select is(public.completion_submit('jeton-lot-h-creneaux-000000000001',
            jsonb_build_object('slots', (select jsonb_build_array(s1, s2, s3) from s)))->>'error',
  'Ce formulaire a déjà été envoyé', 'client : le lien ne sert qu''une fois');

-- ---------- Page client : demande de rappel ----------
select is(public.completion_submit('jeton-lot-h-rappel-0000000000002', '{"mode":"callback","callback_phone":"123"}')->>'ok', 'false',
  'rappel : téléphone contrôlé');
select is(public.completion_submit('jeton-lot-h-rappel-0000000000002', '{"mode":"callback","callback_phone":"06 12 34 56 78","callback_slot":"matin"}')->>'ok',
  'true', 'rappel : demande enregistrée');
select is((select completion_status || ' ' || callback_phone from public.mandates where id = 'e0000000-0000-4000-8000-000000000002'),
  'callback_requested 0612345678', 'rappel : statut et numéro');
select is((select count(*)::int from public.notifications where mandate_id = 'e0000000-0000-4000-8000-000000000002'
            and title = 'TEST-RDFS : rappel demandé par le client'), 1, 'rappel : le gestionnaire est prévenu');

-- ---------- Demande de complétion par le gestionnaire ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(public.manager_completion_prepare('e0000000-0000-4000-8000-000000000002')->>'email', 'jeanne@exemple.fr',
  'demande de complétion : préparée pour le bénéficiaire');
select throws_like($$ select public.manager_completion_prepare('e0000000-0000-4000-8000-000000000002') $$,
  'Une demande vient d''être envoyée%', 'demande de complétion : pas deux envois en 2 minutes');
select throws_like($$ select public.manager_completion_prepare('e0000000-0000-4000-8000-000000000004') $$,
  'Ce mandat est déjà complet', 'demande de complétion : inutile sur un mandat complet');
select throws_like($$ select public.manager_completion_prepare('e0000000-0000-4000-8000-000000000003') $$,
  'Mandat introuvable dans votre organisation', 'demande de complétion : cloisonnement');

-- ---------- Imports ----------
select tests.as_postgres();
insert into public.insurers (id, organization_id, name) values
  ('70000000-0000-4000-8000-0000000000a1', 'a0000000-0000-4000-8000-000000000001', 'Assureur test A'),
  ('70000000-0000-4000-8000-0000000000b1', 'a0000000-0000-4000-8000-000000000002', 'Assureur test B');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_like($$ select public.mandate_import_start('70000000-0000-4000-8000-0000000000b1', 'f.csv', 2) $$,
  'Choisissez un assureur valide', 'import : assureur d''une autre organisation refusé');
select set_config('test.import', public.mandate_import_start('70000000-0000-4000-8000-0000000000a1', 'f.csv', 2)::text, true);
select tests.as_postgres();
update public.mandates set import_id = current_setting('test.import')::uuid, insurer_id = '70000000-0000-4000-8000-0000000000a1',
       insurer_file_number = case id when 'e0000000-0000-4000-8000-000000000001' then 'D-1' else 'D-2' end
 where id in ('e0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000002');
update public.mandates set completion_status = 'incomplete' where id = 'e0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.mandate_import_finish(current_setting('test.import')::uuid, 2, 0) $$, 'import : trace clôturée');
select is(cardinality(public.mandate_ids_for_import(current_setting('test.import')::uuid)), 2, 'import : ses 2 mandats');
select is(public.insurer_existing_file_numbers('70000000-0000-4000-8000-0000000000a1', array['d-1 ', 'X-9']), array['D-1'],
  'import : n° de dossier déjà utilisé détecté (casse et espaces ignorés)');
select is(jsonb_array_length(public.mandate_imports_list('70000000-0000-4000-8000-0000000000a1')), 1, 'import : liste des imports de l''assureur');
select is(public.manager_completion_bulk(current_setting('test.import')::uuid), '{"queued":1,"no_email":0,"skipped":1}'::jsonb,
  'envoi groupé : seul le mandat incomplet sans demande en cours reçoit le lien');
select tests.as_user('b0000000-0000-4000-8000-000000000002');
select is(cardinality(public.mandate_ids_for_import(current_setting('test.import')::uuid)), 0, 'import : invisible pour une autre organisation');
select throws_like($$ select public.manager_completion_bulk(current_setting('test.import')::uuid) $$, 'Import introuvable',
  'envoi groupé : cloisonnement');

-- ---------- PLO : sélection, décision, contestation ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.plo_select(0, 0, 0, 0, true, null) $$, 'PLO : sélection enregistrée');
select lives_ok($$ select public.plo_data() $$, 'PLO : page de sélection');
select tests.as_postgres();
select ok(exists (select 1 from public.plo_decision_experts de join public.plo_decisions d on d.id = de.decision_id
                   where d.organization_id = 'a0000000-0000-4000-8000-000000000001' and de.expert_id = 'c0000000-0000-4000-8000-000000000001'),
  'PLO : la décision garde les experts de la base de l''organisation');
select lives_ok($$ select public.plo_expert_scores() $$, 'PLO : scores de tous les experts');
select set_config('test.decision', (select id::text from public.plo_decisions where organization_id = 'a0000000-0000-4000-8000-000000000001'
                                    order by created_at desc limit 1), true);
select tests.as_user('b0000000-0000-4000-8000-000000000003');  -- Sophie
select ok(jsonb_array_length(public.expert_plo_decisions()) >= 1, 'PLO : l''expert voit la décision qui le concerne');
select is(public.expert_plo_contest(current_setting('test.decision')::uuid, 'court')->>'ok', 'false', 'contestation : motif de 10 caractères minimum');
select is(public.expert_plo_contest(current_setting('test.decision')::uuid, 'Je souhaite une révision humaine')->>'ok', 'true', 'contestation : enregistrée');
select is(public.expert_plo_contest(current_setting('test.decision')::uuid, 'Je souhaite une révision humaine')->>'ok', 'false',
  'contestation : une seule demande ouverte à la fois');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(jsonb_array_length(public.plo_contestations_list()), 1, 'contestation : visible par le superviseur');
select set_config('test.contest', public.plo_contestations_list()->0->>'id', true);
select is(public.plo_contestation_close(current_setting('test.contest')::uuid, 'acceptee', 'ok')->>'ok', 'false', 'contestation : réponse motivée obligatoire');
select is(public.plo_contestation_close(current_setting('test.contest')::uuid, 'acceptee', 'Révision faite, vous êtes retenue')->>'ok', 'true',
  'contestation : traitée');
select tests.as_postgres();
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-000000000003'
            and title = 'Réponse à votre contestation'), 1, 'contestation : l''expert reçoit la réponse');

-- ---------- Redrop : le mandat -R part seul quand les créneaux sont choisis ----------
update public.mandates set status = 'waiting_report', assigned_expert_id = 'c0000000-0000-4000-8000-000000000001', started_at = now()
 where id = 'e0000000-0000-4000-8000-000000000001';
insert into public.rdf_reports (mandate_id, created_by, status, submitted_at)
values ('e0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000003', 'submitted', now());
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(public.manager_redrop_mandate('e0000000-0000-4000-8000-000000000001', 'Photos manquantes', 'assign', null,
            'c0000000-0000-4000-8000-000000000002', null, true)->>'reference', 'TEST-RDF-R', 'redrop : mandat -R créé, lien envoyé au client');
select tests.as_postgres();
select is((select status::text || ' ' || completion_status from public.mandates where reference = 'TEST-RDF-R'), 'drop_pending awaiting_client',
  'redrop : le -R attend les créneaux du client');
-- Le client choisit ses créneaux (même effet que la page client)
update public.mandates set slot_1_at = (select s1 from s), slot_2_at = (select s2 from s), slot_3_at = (select s3 from s)
 where reference = 'TEST-RDF-R';
select is((select status::text || ' ' || assigned_expert_id::text from public.mandates where reference = 'TEST-RDF-R'),
  'assigned c0000000-0000-4000-8000-000000000002', 'trg_redrop_autolaunch : le -R est lancé seul vers l''expert choisi');

select * from finish();
rollback;
