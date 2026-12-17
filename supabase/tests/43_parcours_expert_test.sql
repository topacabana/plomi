-- Lot G : parcours de l'expert.
--   Médias du rapport (ajout, annotation, copie, liste, suppression), fiche et profil,
--   état de la vérification de présence, archives, signal de rafraîchissement, journaux d'usage.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(33);
select tests.seed();
update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';

select tests.as_user('b0000000-0000-4000-8000-000000000001');
do $$ begin
  perform public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000001","expert_id":"c0000000-0000-4000-8000-000000000001"}]');
end $$;

-- ---------- Médias ----------
select tests.as_user('b0000000-0000-4000-8000-000000000003');  -- Sophie
select throws_like($$ select public.expert_media_save(null, 'e0000000-0000-4000-8000-000000000001',
    'https://x.supabase.co/storage/v1/object/sign/documents/rapports/e0000000-0000-4000-8000-000000000001/a.jpg', 'image/jpeg') $$,
  'Les médias ne peuvent être ajoutés que pendant l''intervention', 'médias : refusés avant le démarrage');
select tests.as_postgres();
update public.mandates set status = 'in_progress', started_at = now() where id = 'e0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_like($$ select public.expert_media_save(null, 'e0000000-0000-4000-8000-000000000001',
    'https://x.supabase.co/storage/v1/object/sign/documents/rapports/e0000000-0000-4000-8000-000000000002/a.jpg', 'photo') $$,
  'Fichier non rattaché à ce mandat', 'médias : un fichier d''un autre mandat est refusé');
create temp table med as select public.expert_media_save(null, 'e0000000-0000-4000-8000-000000000001',
    'https://x.supabase.co/storage/v1/object/sign/documents/rapports/e0000000-0000-4000-8000-000000000001/a.jpg', 'image/jpeg',
    'Fuite sous évier', null, null, null, 2::smallint, 'Cuisine') as m;
select is((select m->>'media_type' from med), 'photo', 'médias : type déduit du fichier (image -> photo)');
select is((public.expert_media_save((select (m->>'id')::uuid from med), 'e0000000-0000-4000-8000-000000000001', null, null,
            'Fuite sous évier, joint usé', 'Annexe 1', 0.4, 0.6))->>'comment',
  'Fuite sous évier, joint usé', 'médias : annotation mise à jour');
select is((public.expert_media_duplicate((select (m->>'id')::uuid from med)))->>'duplicated_from', (select m->>'id' from med),
  'médias : la copie garde son origine');
select is(jsonb_array_length(public.expert_media_list('e0000000-0000-4000-8000-000000000001')), 2, 'médias : liste de l''expert');

select tests.as_user('b0000000-0000-4000-8000-000000000004');  -- Thierry
select is(jsonb_array_length(public.expert_media_list('e0000000-0000-4000-8000-000000000001')), 0, 'médias : un autre expert ne voit rien');
select throws_like($$ select public.expert_media_save(null, 'e0000000-0000-4000-8000-000000000001',
    'https://x.supabase.co/storage/v1/object/sign/documents/rapports/e0000000-0000-4000-8000-000000000001/b.jpg', 'photo') $$,
  'Ce mandat ne vous est pas attribué', 'médias : un autre expert ne peut pas ajouter');
select throws_like($$ select public.expert_media_delete((select (m->>'id')::uuid from med)) $$,
  'Ce mandat ne vous est pas attribué', 'médias : un autre expert ne peut pas supprimer');

select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_media_delete((select (m->>'id')::uuid from med)) $$, 'médias : suppression');
select is(jsonb_array_length(public.expert_media_list('e0000000-0000-4000-8000-000000000001')), 1, 'médias : il reste la copie');

select tests.as_postgres();
update public.experts set status_experts = 'suspendu' where id = 'c0000000-0000-4000-8000-000000000001';
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_like($$ select public.expert_media_save(null, 'e0000000-0000-4000-8000-000000000001',
    'https://x.supabase.co/storage/v1/object/sign/documents/rapports/e0000000-0000-4000-8000-000000000001/c.jpg', 'photo') $$,
  'Compte suspendu%', 'médias : bloqués quand l''expert est suspendu');
select is(public.expert_sync_state()->>'status', 'suspendu', 'signal de rafraîchissement : l''app voit la suspension');
select tests.as_postgres();
update public.experts set status_experts = 'connecte' where id = 'c0000000-0000-4000-8000-000000000001';

-- ---------- Profil ----------
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select throws_like($$ select public.expert_update_profile('{"postal_code":"7831"}') $$, 'Code postal invalide%', 'profil : code postal sur 5 chiffres');
select throws_like($$ select public.expert_update_profile('{"phone":"123"}') $$, 'Numéro de téléphone invalide%', 'profil : téléphone contrôlé');
select throws_like($$ select public.expert_update_profile('{"first_name":" "}') $$, 'Champ obligatoire manquant%', 'profil : prénom obligatoire');
select throws_like($$ select public.expert_update_profile('{"civility":"Dr"}') $$, 'Civilité invalide', 'profil : civilité contrôlée');
select lives_ok($$ select public.expert_update_profile('{"city":"Versailles","postal_code":"78000"}') $$, 'profil : modification valide');
select tests.as_postgres();
select is((select city || ' ' || postal_code from public.experts where id = 'c0000000-0000-4000-8000-000000000001'), 'Versailles 78000',
  'profil : enregistré');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.expert_profile_data() $$, 'profil : page de l''expert');
select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_like($$ select public.expert_profile_data() $$, 'Aucun profil expert%', 'profil : refusé à un compte sans fiche expert');

-- ---------- Vérification de présence ----------
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select is(public.expert_presence_status('e0000000-0000-4000-8000-000000000001')->>'verified', 'false', 'présence : pas encore vérifiée');
select is(public.expert_presence_status('e0000000-0000-4000-8000-000000000001')->>'attempts_left', '5', 'présence : 5 essais disponibles');
select tests.as_user('b0000000-0000-4000-8000-000000000004');
select throws_like($$ select public.expert_presence_status('e0000000-0000-4000-8000-000000000001') $$,
  'Ce mandat ne vous est pas attribué', 'présence : réservée à l''expert du mandat');

-- ---------- Archives ----------
select tests.as_postgres();
insert into public.rdf_reports (id, mandate_id, created_by, status, submitted_at)
values ('80000000-0000-4000-8000-0000000000e1', 'e0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000003', 'submitted', now());
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select is(public.expert_archives()->0->>'reference', 'TEST-RDF', 'archives : le rapport envoyé apparaît');
select is(public.log_expert_archive_action(array['80000000-0000-4000-8000-0000000000e1']::uuid[], 'downloaded'), 1,
  'archives : téléchargement tracé');
select throws_like($$ select public.log_expert_archive_action(array[]::uuid[], 'sent') $$, 'Sélectionnez au moins un mandat', 'archives : sélection obligatoire');
select tests.as_user('b0000000-0000-4000-8000-000000000004');
select is(jsonb_array_length(public.expert_archives()), 0, 'archives : un autre expert ne voit rien');
select throws_like($$ select public.log_expert_archive_action(array['80000000-0000-4000-8000-0000000000e1']::uuid[], 'sent') $$,
  'Archive introuvable', 'archives : un autre expert ne peut pas tracer l''archive de Sophie');

-- ---------- Journaux d'usage ----------
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.log_expert_media_event('e0000000-0000-4000-8000-000000000001', 'capture_time', 12) $$, 'journal : temps de capture');
select throws_like($$ select public.log_expert_media_event('e0000000-0000-4000-8000-000000000001', 'autre') $$, 'Action inconnue', 'journal : action inconnue refusée');
select lives_ok($$ select public.log_expert_archive_filters('{"type":"rdf"}') $$, 'journal : filtres des archives');
select throws_like($$ select public.log_expert_profile_event('autre') $$, 'Action inconnue', 'journal : action de profil inconnue refusée');

select tests.as_postgres();
select * from finish();
rollback;
