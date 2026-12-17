-- Lot C : RGPD (registre, recherche, export, effacement, durées de conservation)
-- et fonctions des tâches planifiées protégées par le jeton du Vault.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(38);
select tests.seed();

-- ---------- Registre des demandes ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');  -- superviseur A
create temp table rq as select public.rgpd_request_add('acces', 'J.M.', 'email', current_date) as r;
select is((select r->>'ok' from rq), 'true', 'registre : demande inscrite');
select is((select (r->>'due_at')::date from rq), (current_date + interval '1 month')::date, 'registre : échéance à un mois');
select is(public.rgpd_request_add('acces', 'X', null, current_date + 1)->>'ok', 'false', 'registre : date de réception future refusée');
select is(public.rgpd_request_add('inconnu', 'X')->>'ok', 'false', 'registre : type inconnu refusé');
select is(public.rgpd_request_close((select (r->>'id')::uuid from rq), 'refusee', '')->>'ok', 'false', 'registre : un refus doit être motivé');
select is(public.rgpd_request_close((select (r->>'id')::uuid from rq), 'traitee', 'Export envoyé')->>'ok', 'true', 'registre : demande clôturée');
select is(public.rgpd_requests_list()->0->>'statut', 'traitee', 'registre : la liste montre le statut');

-- ---------- Recherche d'une personne ----------
select is(public.rgpd_search('jeanne')->0->>'label', 'Jeanne Martin', 'recherche : bénéficiaire trouvé');
select is(jsonb_array_length(public.rgpd_search('j')), 0, 'recherche : au moins 2 caractères');
select is(jsonb_array_length(public.rgpd_search('paul')), 0, 'recherche : personne d''une autre organisation invisible');

-- ---------- Export (droit d'accès) ----------
select is(public.rgpd_beneficiary_export('d0000000-0000-4000-8000-000000000001')->'personne'->>'prenom', 'Jeanne',
  'export : données de la personne');
select is(jsonb_array_length(public.rgpd_beneficiary_export('d0000000-0000-4000-8000-000000000001')->'mandats'), 3,
  'export : ses 3 mandats sont inclus');
select throws_like($$ select public.rgpd_beneficiary_export('d0000000-0000-4000-8000-000000000002') $$,
  'Personne introuvable%', 'export : refusé pour une personne d''une autre organisation');

-- ---------- Données de l'expert ----------
select is(public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000002","expert_id":"c0000000-0000-4000-8000-000000000001"}]')->>'assigned',
  '1', 'Sophie reçoit un mandat');
select tests.as_user('b0000000-0000-4000-8000-000000000003');  -- Sophie
select is(public.expert_export_my_data()->'export'->'fiche_expert'->>'first_name', 'Sophie', 'export expert : sa fiche');
select throws_like($$ select public.expert_delete_profile() $$, 'Terminez ou abandonnez vos mandats en cours%',
  'suppression expert : impossible avec un mandat en cours');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(public.expert_export_my_data()->>'ok', 'false', 'export expert : refusé à un compte sans fiche expert');
select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry, sans mandat
select lives_ok($$ select public.expert_delete_profile() $$, 'suppression expert : possible sans mandat en cours');
select tests.as_postgres();
select is((select count(*)::int from public.activity_logs where action = 'profile_deleted'
            and new_values_json->>'expert_id' = 'c0000000-0000-4000-8000-000000000002'), 1, 'suppression expert : tracée');

-- ---------- Effacement d'un bénéficiaire ----------
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select alike(public.rgpd_beneficiary_erase('d0000000-0000-4000-8000-000000000001')->>'error', 'Un mandat est encore en cours%',
  'effacement : refusé tant qu''un mandat est en cours');
select tests.as_postgres();
update public.mandates set status = 'cancelled' where beneficiary_id = 'd0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select is(public.rgpd_beneficiary_erase('d0000000-0000-4000-8000-000000000001', 'Demande du client')->>'ok', 'true', 'effacement : effectué');
select tests.as_postgres();
select is((select first_name || '/' || coalesce(mobile_phone, 'null') from public.beneficiaries where id = 'd0000000-0000-4000-8000-000000000001'),
  'Anonymisé/null', 'effacement : nom et téléphone effacés');
select is((select count(*)::int from public.mandates where beneficiary_id = 'd0000000-0000-4000-8000-000000000001'
            and address_line_1 <> 'Adresse anonymisée'), 0, 'effacement : adresses des mandats anonymisées');

-- ---------- Durées de conservation ----------
update public.mandates set entry_code = '1234A' where id = 'e0000000-0000-4000-8000-000000000001';
select lives_ok($$ select public.retention_sweep(true) $$, 'conservation : simulation');
select is((select entry_code from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), '1234A',
  'conservation : la simulation ne modifie rien');
select lives_ok($$ select public.retention_sweep(false) $$, 'conservation : passage réel');
select is((select entry_code from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), null,
  'conservation : code d''accès effacé sur un mandat clos');

-- ---------- Tâches planifiées : jeton du Vault obligatoire ----------
select ok(not public.cron_token_ok(null) and not public.cron_token_ok('faux'), 'cron_token_ok : jeton absent ou faux refusé');
select throws_like($$ select public.mandate_freeze_pending('faux') $$, 'Jeton invalide', 'PDF figé : jeton faux refusé');
select throws_like($$ select public.beneficiary_outbox_pending('faux') $$, 'Jeton invalide', 'e-mails bénéficiaire : jeton faux refusé');
select throws_like($$ select public.storage_purge_pending('faux') $$, 'Jeton invalide', 'purge des fichiers : jeton faux refusé');
select throws_like($$ select public.travel_pending('faux') $$, 'Jeton invalide', 'temps de trajet : jeton faux refusé');

select throws_like($$ select public.travel_pending(null) $$, 'Jeton invalide', 'temps de trajet : jeton vide refusé, même sans secret dans le Vault');
select throws_like($$ select public.storage_purge_pending(null) $$, 'Jeton invalide', 'purge des fichiers : jeton vide refusé');
select throws_like($$ select public.geocode_pending(null, 1, null) $$, 'Jeton invalide', 'géocodage : jeton vide refusé');
select ok(not public.cron_token_ok(''), 'cron_token_ok : jeton vide refusé');
select ok(not has_function_privilege('authenticated', 'public.travel_pending(text,integer)', 'execute'),
  'travel_pending (qui renvoie la clé Google) n''est pas appelable par un compte connecté');
select ok(not has_function_privilege('authenticated', 'public.travel_save(text,uuid,uuid,integer,numeric,text)', 'execute'),
  'travel_save n''est pas appelable par un compte connecté');

select * from finish();
rollback;
