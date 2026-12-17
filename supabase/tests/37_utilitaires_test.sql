-- Lot D : fonctions utilitaires (formats, import CSV, recherche, libellés, durées, zones, RGPD).
-- Fonctions pures : aucune donnée de test nécessaire.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(44);

-- Formats
select is(public.normalize_digits('78 310'), '78310', 'normalize_digits : code postal sans espace');
select is(public.normalize_digits('123 456 789 00012'), '12345678900012', 'normalize_digits : SIRET');
select is(public.normalize_digits(''), null, 'normalize_digits : vide -> null');
select is(public.normalize_email('  Jean.DUPONT@Mail.FR '), 'jean.dupont@mail.fr', 'normalize_email : minuscules, sans espaces');
select is(public.normalize_email(''), null, 'normalize_email : vide -> null');
select is(public.normalize_phone('06 12-34.56/78'), '0612345678', 'normalize_phone : séparateurs retirés');
select is(public.normalize_phone('0033 6 12 34 56 78'), '+33612345678', 'normalize_phone : 00 devient +');
select is(public.normalize_phone('  '), null, 'normalize_phone : blanc -> null');

-- Contrôles de saisie
select ok(public.is_valid_email('a@b.fr'), 'is_valid_email : adresse valide');
select ok(not public.is_valid_email('a@b'), 'is_valid_email : domaine sans extension refusé');
select ok(not public.is_valid_email('pas un mail'), 'is_valid_email : texte refusé');
select ok(public.is_valid_email(null), 'is_valid_email : champ facultatif vide accepté');
select ok(public.is_valid_phone('0612345678'), 'is_valid_phone : mobile français');
select ok(public.is_valid_phone('+33612345678'), 'is_valid_phone : +33');
select ok(public.is_valid_phone('+4915112345678'), 'is_valid_phone : international');
select ok(not public.is_valid_phone('061234'), 'is_valid_phone : trop court refusé');
select ok(not public.is_valid_phone('1612345678'), 'is_valid_phone : sans 0 initial refusé');

-- Import CSV
select is(public.csv_normalize('Téléphone  Mobile !'), 'telephone mobile', 'csv_normalize : sans accents ni ponctuation');
select is(public.csv_parse(E'a;b\n"c;d";"e ""f"""\n"g\nh";i', ';'),
  '[["a","b"],["c;d","e \"f\""],["g\nh","i"]]'::jsonb,
  'csv_parse : séparateur entre guillemets, "" échappés, retour à la ligne dans une cellule');
select is(public.csv_to_date('5/3/26'), '2026-03-05', 'csv_to_date : j/m/aa');
select is(public.csv_to_date('2026-12-01'), '2026-12-01', 'csv_to_date : format ISO');
select is(public.csv_to_date('n''importe'), null, 'csv_to_date : texte illisible -> null');
select is(public.csv_to_datetime('12/11/2026 14h30')::timestamptz, '2026-11-12 13:30:00+00'::timestamptz, 'csv_to_datetime : heure de Paris (hiver) en UTC');
select is(public.csv_to_datetime('12/07/2026 09:15')::timestamptz, '2026-07-12 07:15:00+00'::timestamptz, 'csv_to_datetime : heure d''été');
select is(public.csv_to_datetime('12/11/2026')::timestamptz, '2026-11-12 08:00:00+00'::timestamptz, 'csv_to_datetime : 9 h par défaut');

-- Recherche
select is(public.search_fold('ÉLÉonore Çà'), 'eleonore ca', 'search_fold : minuscules sans accents');
select ok(public.search_match('Jean-Pierre Martin', 'jean pierre'), 'search_match : le tiret sépare les mots');
select ok(public.search_match('tel 06 12 34 56 78', '0612'), 'search_match : chiffres cherchés sans les espaces');
select ok(public.search_match('Éléonore', 'ELEO'), 'search_match : sans accents ni casse');
select ok(not public.search_match('Martin', 'dupont'), 'search_match : mot absent');
select ok(public.search_match('x', ''), 'search_match : recherche vide = tout');

-- Libellés et durées
select is(public.mandate_status_label('drop_pending'), 'Liste de drop', 'mandate_status_label : liste de drop');
select is(public.mandate_status_label('closed'), 'Clôturé', 'mandate_status_label : clôturé');
select is(public.dashboard_duration(interval '3 days 4 hours 5 min'), '3 j 4 h', 'dashboard_duration : jours et heures');
select is(public.dashboard_duration(interval '5 hours 12 min'), '5 h 12', 'dashboard_duration : heures et minutes');
select is(public.dashboard_duration(interval '18 min'), '18 min', 'dashboard_duration : minutes');

-- Zones de couverture
select is(public.coverage_zone_departments('Île-de-France'), array['75','77','78','91','92','93','94','95'], 'coverage_zone_departments : Île-de-France = 8 départements');
select is(public.coverage_zone_departments('Yvelines (78), Essonne (91)'), array['78','91'], 'coverage_zone_departments : départements entre parenthèses');
select is(public.coverage_zone_departments('78, 92 et 2A'), array['2A','78','92'], 'coverage_zone_departments : Corse comprise');

-- RGPD : initiales et anonymisation du journal
select is(public.rgpd_initials(' jean ', 'dupont'), 'J.D.', 'rgpd_initials');
select is(public.anonymize_log_motif('Abandon expert : client absent'), 'Abandon expert', 'anonymize_log_motif : libellé système gardé');
select is(public.anonymize_log_motif('mon texte perso'), 'Motif anonymisé', 'anonymize_log_motif : texte libre effacé');
select ok(not (public.anonymize_log_json('{"status":"closed","comment":"secret","count":3}'::jsonb) ? 'comment'),
  'anonymize_log_json : le commentaire libre est retiré');
select is(public.anonymize_log_json('{"status":"closed","comment":"secret","count":3}'::jsonb)->>'status', 'closed',
  'anonymize_log_json : le statut est gardé');

select * from finish();
rollback;
