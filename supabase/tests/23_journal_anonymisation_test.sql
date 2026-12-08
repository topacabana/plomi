-- Journal d'activité : anonymisé à 12 mois (statistiques intactes), supprimé à 5 ans.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(9);

-- trois lignes : une récente, une de 13 mois (abandon expert avec texte libre), une de 6 ans
insert into public.activity_logs (id, entity_type, entity_id, action, old_values_json, new_values_json, ip_address, user_agent, created_at) values
  ('f2300000-0000-4000-8000-000000000001', 'mandate', 'f2300000-0000-4000-8000-0000000000e1', 'status_transition',
   '{"status":"in_progress"}', '{"status":"suspended","motif":"Abandon expert : M. Durand injoignable au 06 00 00 00 00"}',
   '10.0.0.1', 'Mozilla', now() - interval '2 days'),
  ('f2300000-0000-4000-8000-000000000002', 'mandate', 'f2300000-0000-4000-8000-0000000000e1', 'status_transition',
   '{"status":"in_progress"}', '{"status":"suspended","motif":"Abandon expert : M. Durand injoignable au 06 00 00 00 00","expert_id":"f2300000-0000-4000-8000-0000000000aa"}',
   '10.0.0.1', 'Mozilla', now() - interval '13 months'),
  ('f2300000-0000-4000-8000-000000000003', 'mandate', 'f2300000-0000-4000-8000-0000000000e1', 'mandate_comment',
   null, '{"status":"closed","comment":"Bénéficiaire M. Durand, code porte 1234"}',
   null, null, now() - interval '13 months'),
  ('f2300000-0000-4000-8000-000000000004', 'mandate', 'f2300000-0000-4000-8000-0000000000e1', 'status_transition',
   '{"status":"assigned"}', '{"status":"drop_pending","motif":"Doublon signalé par M. Durand"}',
   null, null, now() - interval '6 years');

select lives_ok($$ select public.retention_sweep(false) $$, 'le balayage de conservation passe');

select is((select new_values_json->>'motif' from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000002'),
          'Abandon expert', 'à 13 mois : le motif garde seulement le libellé système');
select ok((select ip_address is null and user_agent is null from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000002'),
          'à 13 mois : IP et navigateur effacés');
select is((select new_values_json->>'expert_id' from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000002'),
          'f2300000-0000-4000-8000-0000000000aa', 'à 13 mois : les données structurées restent');
select ok(not ((select new_values_json from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000003') ? 'comment'),
          'à 13 mois : le commentaire libre est retiré');
-- même filtre que expert_quality_stats : l'abandon est toujours compté
select is((select count(*)::int from public.activity_logs l
            where l.entity_id = 'f2300000-0000-4000-8000-0000000000e1' and l.action = 'status_transition'
              and l.new_values_json->>'status' = 'suspended'
              and coalesce(l.new_values_json->>'motif', l.new_values_json->>'comment', '') ilike 'Abandon expert%'),
          2, 'les statistiques comptent toujours les deux abandons');
select is((select new_values_json->>'motif' from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000001'),
          'Abandon expert : M. Durand injoignable au 06 00 00 00 00', 'ligne récente : intacte');
select ok(not exists (select 1 from public.activity_logs where id = 'f2300000-0000-4000-8000-000000000004'),
          'à 6 ans : la ligne est supprimée');
select is(public.anonymize_log_motif('Doublon signalé par M. Durand'), 'Motif anonymisé',
          'un motif sans libellé système est entièrement effacé');

select * from finish();
rollback;
