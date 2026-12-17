-- Lot B : déclencheurs (ils agissent sans être appelés).
--   Organisation imposée, formats, référence MAN-xxxx, étape du mandat, garde du bénéficiaire,
--   complétion (3 créneaux), visibilité carte, nom de l'expert recopié, notifications,
--   normalisation des notifications, rapport validé à la clôture.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(25);
select tests.seed();

-- Second gestionnaire (C) dans l'organisation A, pour recevoir les notifications
insert into auth.users (id, email, aud, role)
values ('b0000000-0000-4000-8000-0000000000c3', 'gestionnaire.c3@test.local', 'authenticated', 'authenticated');
insert into public.user_profiles (id, email, role, organization_id, is_supervisor)
values ('b0000000-0000-4000-8000-0000000000c3', 'gestionnaire.c3@test.local', 'gestionnaire_assurance',
        'a0000000-0000-4000-8000-000000000001', false)
on conflict (id) do update set role = excluded.role, organization_id = excluded.organization_id, is_supervisor = false;
update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';

-- ---------- Organisation imposée et formats ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');  -- gestionnaire A
insert into public.beneficiaries (id, organization_id, first_name, last_name, mobile_phone, email)
values ('d0000000-0000-4000-8000-0000000000b1', 'a0000000-0000-4000-8000-000000000002', 'Luc', 'Format', '06 11 22 33 44', ' X@Y.FR ');
select tests.as_postgres();
select is((select organization_id from public.beneficiaries where id = 'd0000000-0000-4000-8000-0000000000b1'),
  'a0000000-0000-4000-8000-000000000001'::uuid, 'force_manager_org : le bénéficiaire est rangé dans l''organisation du gestionnaire');
select is((select mobile_phone || ' ' || email from public.beneficiaries where id = 'd0000000-0000-4000-8000-0000000000b1'),
  '0611223344 x@y.fr', 'trg_beneficiaries_formats : téléphone et e-mail normalisés');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_ok($$ insert into public.beneficiaries (organization_id, first_name, last_name, mobile_phone)
                    values ('a0000000-0000-4000-8000-000000000001', 'Bad', 'Phone', '123') $$,
  '23514', null, 'trg_beneficiaries_formats : téléphone invalide refusé');

-- ---------- Création d'un mandat : référence, organisation, étape, formats, notification ----------
insert into public.mandates (id, insurance_org_id, created_by_user_id, beneficiary_id, mandate_type, address_line_1, postal_code, city, status, latitude, longitude)
values ('e0000000-0000-4000-8000-0000000000b1', 'a0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001',
        'd0000000-0000-4000-8000-0000000000b1', 'rdf', '4 rue du Test', '78 310', 'Coignières', 'draft', 48.75, 1.92);
select tests.as_postgres();
select matches((select reference from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'), '^MAN-[0-9]{4,}$',
  'generate_mandate_reference : référence MAN-xxxx attribuée');
select is((select insurance_org_id from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'),
  'a0000000-0000-4000-8000-000000000001'::uuid, 'force_manager_org : le mandat est rangé dans l''organisation du gestionnaire');
select is((select workflow_stage::text from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'), 'pending',
  'update_workflow_stage : un brouillon est « en attente »');
select is((select postal_code from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'), '78310',
  'trg_mandates_formats : code postal normalisé');
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-0000000000c3'
            and mandate_id = 'e0000000-0000-4000-8000-0000000000b1' and title like '% créé'), 1,
  'trg_notify_mandate_created : l''autre gestionnaire est prévenu de la création');

-- ---------- Garde du bénéficiaire ----------
insert into public.beneficiaries (id, organization_id, first_name, last_name)
values ('d0000000-0000-4000-8000-0000000000b2', 'a0000000-0000-4000-8000-000000000001', 'Sans', 'Contact');
select throws_like($$ insert into public.mandates (insurance_org_id, created_by_user_id, beneficiary_id, mandate_type, address_line_1, postal_code, city, status)
                      values ('a0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
                              'd0000000-0000-4000-8000-0000000000b2', 'rdf', '5 rue du Test', '78310', 'Coignières', 'drop_pending') $$,
  'Le bénéficiaire doit avoir un nom, un prénom et un téléphone ou un e-mail%',
  'trg_mandate_beneficiary_guard_insert : pas de mandat diffusé sans moyen de contacter le bénéficiaire');

-- ---------- Complétion : 3 créneaux avant diffusion ----------
update public.mandates set completion_status = 'incomplete' where id = 'e0000000-0000-4000-8000-0000000000b1';
select is((select completion_status::text from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'), 'incomplete',
  'trg_mandate_completion : sans 3 créneaux, le mandat reste incomplet');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_like($$ select public.drop_mandate('e0000000-0000-4000-8000-0000000000b1') $$,
  '%incomplet : 3 créneaux sont nécessaires%', 'trg_mandate_completion_guard : un mandat incomplet ne part pas sur la carte');
select tests.as_postgres();
update public.mandates set slot_1_at = '2027-01-20 09:00+01', slot_2_at = '2027-01-21 09:00+01', slot_3_at = '2027-01-22 09:00+01'
 where id = 'e0000000-0000-4000-8000-0000000000b1';
select is((select completion_status::text from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'), 'complete',
  'trg_mandate_completion : 3 créneaux renseignés, le mandat devient complet');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.drop_mandate('e0000000-0000-4000-8000-0000000000b1') $$, 'trg_mandate_completion_guard : complet, le mandat part');
select tests.as_postgres();
select is((select workflow_stage::text || '/' || visible_on_map::text from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'),
  'active/true', 'update_workflow_stage et sync_mandate_visibility : actif et visible sur la carte');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.transition_mandate_status('e0000000-0000-4000-8000-0000000000b1', 'drop_pending', null, 'Retour en liste') $$,
  'retour en liste de drop');
select tests.as_postgres();
select ok(not (select visible_on_map from public.mandates where id = 'e0000000-0000-4000-8000-0000000000b1'),
  'sync_mandate_visibility : hors de la carte en liste de drop');

-- ---------- Attribution : nom recopié, notifications ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is((public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"}]'))->>'assigned',
  '1', 'attribution manuelle à Sophie');
select tests.as_postgres();
select is((select expert_first_name || ' ' || expert_last_name from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'),
  'Sophie Test', 'update_expert_names : le nom de l''expert est recopié sur le mandat');
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-000000000003'
            and mandate_id = 'e0000000-0000-4000-8000-000000000001' and title = 'Nouveau mandat attribué'), 1,
  'trg_notify_expert_assignment : Sophie est prévenue');
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-0000000000c3'
            and mandate_id = 'e0000000-0000-4000-8000-000000000001' and title = 'TEST-RDF attribué'), 1,
  'trg_notify_status_transition : l''autre gestionnaire voit l''attribution');

select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.manager_reassign_mandate('e0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 'Expert indisponible') $$,
  'réattribution à Thierry');
select tests.as_postgres();
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-000000000003'
            and mandate_id = 'e0000000-0000-4000-8000-000000000001' and title = 'Attribution retirée'), 1,
  'trg_notify_expert_assignment : Sophie est prévenue du retrait');

-- ---------- Normalisation des notifications ----------
insert into public.notifications (id, user_id, type, title, entity_type, entity_id)
values ('90000000-0000-4000-8000-0000000000b1', 'b0000000-0000-4000-8000-000000000001', 'system', 'Test', 'mandate', 'e0000000-0000-4000-8000-000000000002');
select is((select mandate_id from public.notifications where id = '90000000-0000-4000-8000-0000000000b1'),
  'e0000000-0000-4000-8000-000000000002'::uuid, 'trg_notifications_normaliser : mandate_id déduit de entity_id');

-- ---------- Clôture : rapport validé, étape archivée ----------
insert into public.rdf_reports (id, mandate_id, status)
values ('80000000-0000-4000-8000-0000000000b1', 'e0000000-0000-4000-8000-000000000001', 'submitted');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'closed', null, 'Clôture test') $$,
  'clôture du mandat');
select tests.as_postgres();
select is((select status::text from public.rdf_reports where id = '80000000-0000-4000-8000-0000000000b1'), 'validated',
  'trg_validate_report_on_close : le rapport envoyé passe en « validé »');

select * from finish();
rollback;
