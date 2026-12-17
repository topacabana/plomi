-- Lot A : règles du cœur métier.
--   Prise en charge depuis la carte (CGU, un seul mandat à la fois, premier arrivé, listes ciblées, créneaux),
--   verrou de 10 min entre gestionnaires, détection de doublon, bénéficiaire retrouvé ou créé,
--   commentaires de mandat, validation de présence par le gestionnaire, reprise d'un mandat suspendu.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(39);
select tests.seed();

-- Un second gestionnaire (C) dans l'organisation A, et deux listes d'experts : L1 = {Sophie}, L2 = {Thierry}
insert into auth.users (id, email, aud, role)
values ('b0000000-0000-4000-8000-0000000000c2', 'gestionnaire.c@test.local', 'authenticated', 'authenticated');
insert into public.user_profiles (id, email, role, organization_id, is_supervisor, first_name, last_name)
values ('b0000000-0000-4000-8000-0000000000c2', 'gestionnaire.c@test.local', 'gestionnaire_assurance',
        'a0000000-0000-4000-8000-000000000001', false, 'Claire', 'Test')
on conflict (id) do update set role = excluded.role, organization_id = excluded.organization_id,
  is_supervisor = false, first_name = excluded.first_name, last_name = excluded.last_name;
update public.user_profiles set first_name = 'Alain', last_name = 'Test' where id = 'b0000000-0000-4000-8000-000000000001';

insert into public.expert_lists (id, organization_id, name) values
  ('f0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'L1 test'),
  ('f0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'L2 test');
insert into public.expert_list_members (list_id, expert_id) values
  ('f0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001'),
  ('f0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000002');

-- ---------- Drop puis prise en charge depuis la carte ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');  -- gestionnaire A
select lives_ok($$ select public.drop_mandate('e0000000-0000-4000-8000-000000000001') $$, 'drop_mandate : le mandat part sur la carte');
select tests.as_postgres();
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'dropped', 'drop_mandate : statut « sur la carte »');
select ok((select visible_on_map from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'drop_mandate : visible sur la carte');

select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry, CGU non acceptées
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000001') $$,
  'Veuillez accepter les conditions%', 'claim : refusé sans CGU en vigueur');

select tests.as_user('b0000000-0000-4000-8000-000000000003');  -- Sophie
select isnt(public.expert_claim_mandate('e0000000-0000-4000-8000-000000000001'), null, 'claim : Sophie prend le mandat');
select tests.as_postgres();
select is((select status::text || '/' || assigned_expert_id::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'),
  'assigned/c0000000-0000-4000-8000-000000000001', 'claim : mandat attribué à Sophie');
select ok(not (select visible_on_map from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'claim : le mandat quitte la carte');

update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';
select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry, CGU acceptées
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000001') $$,
  'Ce mandat n''est plus disponible%', 'claim : premier arrivé, le second expert est refusé');

-- ---------- Listes ciblées et créneaux ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.drop_mandate('e0000000-0000-4000-8000-000000000002', array['f0000000-0000-4000-8000-000000000001']::uuid[]) $$,
  'drop_mandate : diffusion réservée à la liste L1');

select tests.as_user('b0000000-0000-4000-8000-000000000003');  -- Sophie a déjà un mandat
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000002') $$,
  'Vous avez déjà un mandat à traiter%', 'claim : un seul mandat attribué à la fois');

select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry n'est pas dans L1
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000002') $$,
  'Ce mandat est réservé à d''autres listes%', 'claim : refusé hors des listes ciblées');

select tests.as_postgres();
update public.mandates set target_list_ids = array['f0000000-0000-4000-8000-000000000002']::uuid[],
       slot_1_at = '2027-01-20 09:00+01', slot_2_at = '2027-01-21 14:00+01'
 where id = 'e0000000-0000-4000-8000-000000000002';

select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry est dans L2
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000002') $$,
  'Veuillez choisir un créneau%', 'claim : créneau obligatoire quand le client en a proposé');
select throws_like($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000002', '2027-01-22 10:00+01') $$,
  'Créneau invalide%', 'claim : créneau hors des propositions refusé');
select lives_ok($$ select public.expert_claim_mandate('e0000000-0000-4000-8000-000000000002', '2027-01-21 14:00+01') $$,
  'claim : créneau proposé accepté');
select tests.as_postgres();
select is((select selected_slot_at from public.mandates where id = 'e0000000-0000-4000-8000-000000000002'),
  '2027-01-21 14:00+01'::timestamptz, 'claim : le créneau choisi est enregistré');
select is((select list_id from public.mandate_assignments where mandate_id = 'e0000000-0000-4000-8000-000000000002' and status = 'accepted'),
  'f0000000-0000-4000-8000-000000000002'::uuid, 'claim : l''attribution garde la liste qui a donné accès');

-- ---------- Verrou de 10 min entre gestionnaires ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');  -- A verrouille le brouillon
select is(jsonb_array_length(public.lock_mandates(array['e0000000-0000-4000-8000-000000000004']::uuid[])->'blocked'), 0,
  'verrou : A verrouille un mandat libre');
select tests.as_user('b0000000-0000-4000-8000-0000000000c2');  -- C le demande
select is(public.lock_mandates(array['e0000000-0000-4000-8000-000000000004']::uuid[])->'blocked'->0->>'holder', 'Alain Test',
  'verrou : C est bloqué et voit le nom de A');
select throws_like($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000004', 'drop_pending') $$,
  '%en cours de traitement par Alain Test', 'verrou : la machine à états refuse aussi C');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select lives_ok($$ select public.release_mandates(array['e0000000-0000-4000-8000-000000000004']::uuid[]) $$, 'verrou : A libère le mandat');
select tests.as_user('b0000000-0000-4000-8000-0000000000c2');
select is(jsonb_array_length(public.lock_mandates(array['e0000000-0000-4000-8000-000000000004']::uuid[])->'blocked'), 0,
  'verrou : C peut ensuite le prendre');

-- ---------- Doublon et bénéficiaire ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select isnt(public.mandate_open_duplicate('JEANNE', '1 rue du test', null), null, 'doublon : même prénom et même adresse');
select isnt(public.mandate_open_duplicate('Jeanne', 'Autre adresse', '06 00 00 00 01'), null, 'doublon : même prénom et même téléphone');
select is(public.mandate_open_duplicate('Paul', '2 rue du Test', null), null, 'doublon : un mandat d''une autre organisation n''est pas vu');
select is(public.mandate_open_duplicate('Jeanne', 'Autre adresse', '0699999999'), null, 'doublon : prénom seul ne suffit pas');

select is(public.resolve_beneficiary('{"first_name":"JEANNE","last_name":"martin","email":"J@X.FR"}'),
  'd0000000-0000-4000-8000-000000000001'::uuid, 'bénéficiaire : retrouvé par prénom et nom, sans tenir compte de la casse');
select tests.as_postgres();
select is((select email from public.beneficiaries where id = 'd0000000-0000-4000-8000-000000000001'), 'j@x.fr',
  'bénéficiaire : l''e-mail fourni complète la fiche existante');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select isnt(public.resolve_beneficiary('{"first_name":"Nouveau","last_name":"Client"}'),
  'd0000000-0000-4000-8000-000000000001'::uuid, 'bénéficiaire : créé s''il n''existe pas');
select throws_like($$ select public.resolve_beneficiary('{"first_name":"Sans"}') $$,
  'Le nom et le prénom du bénéficiaire sont obligatoires', 'bénéficiaire : nom obligatoire');

-- ---------- Commentaires de mandat ----------
select is(public.manager_mandate_comment_add('e0000000-0000-4000-8000-000000000004', '  ')->>'ok', 'false', 'commentaire : vide refusé');
select is(jsonb_array_length(public.manager_mandate_comment_add('e0000000-0000-4000-8000-000000000004', 'Client rappelé')->'comments'), 1,
  'commentaire : ajouté à la liste');
select tests.as_postgres();
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-0000000000c2'
            and mandate_id = 'e0000000-0000-4000-8000-000000000004' and title like '💬%' and not is_read), 1,
  'commentaire : l''autre gestionnaire est notifié');
select tests.as_user('b0000000-0000-4000-8000-0000000000c2');
select is(public.manager_mandate_comments('e0000000-0000-4000-8000-000000000004')->'comments'->0->>'mine', 'false',
  'commentaire : C le lit, il n''en est pas l''auteur');
select tests.as_postgres();
select is((select count(*)::int from public.notifications where user_id = 'b0000000-0000-4000-8000-0000000000c2'
            and mandate_id = 'e0000000-0000-4000-8000-000000000004' and title like '💬%' and not is_read), 0,
  'commentaire : la lecture marque la notification comme lue');
select tests.as_user('b0000000-0000-4000-8000-000000000002');  -- gestionnaire B, autre organisation
select is(public.manager_mandate_comment_add('e0000000-0000-4000-8000-000000000004', 'intrus')->>'ok', 'false',
  'commentaire : refusé sur le mandat d''une autre organisation');

-- ---------- Validation de présence par le gestionnaire ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(public.manager_validate_presence('e0000000-0000-4000-8000-000000000001', 'court')->>'ok', 'false',
  'présence : motif de 10 caractères minimum');
select is(public.manager_validate_presence('e0000000-0000-4000-8000-000000000001', 'Appel au bénéficiaire, expert sur place')->>'ok', 'true',
  'présence : validée par le gestionnaire');

-- ---------- Suspension puis reprise du mandat ----------
select lives_ok($$ select public.transition_mandate_status('e0000000-0000-4000-8000-000000000001', 'suspended', null, 'Test de reprise') $$,
  'reprise : mandat attribué mis en pause');
select is(public.resume_mandate('e0000000-0000-4000-8000-000000000001'), 'assigned', 'reprise : le mandat revient à son état précédent');

select tests.as_postgres();
select * from finish();
rollback;
