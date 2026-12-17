-- Lot F : tâches automatiques (pg_cron) et indicateurs.
--   Suspension automatique d'un expert qui ne démarre pas, escalade de priorité, rappel de RDV,
--   PDF figé remis à zéro à la réouverture, super archivage, listes automatiques, indicateurs.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(22);
select tests.seed();
update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';

-- ---------- Suspension automatique ----------
-- Sophie prend TEST-RDF sur la carte (attribution automatique) ; Thierry reçoit TEST-RDFS à la main.
select tests.as_user('b0000000-0000-4000-8000-000000000001');
do $$ begin
  perform public.drop_mandate('e0000000-0000-4000-8000-000000000001');
  perform public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000002","expert_id":"c0000000-0000-4000-8000-000000000002"}]');
end $$;
select tests.as_user('b0000000-0000-4000-8000-000000000003');
do $$ begin perform public.expert_claim_mandate('e0000000-0000-4000-8000-000000000001'); end $$;
select tests.as_postgres();
-- Les deux attributions datent d'avant-hier et aucun mandat n'a démarré
update public.mandates set assigned_at = now() - interval '2 days'
 where id in ('e0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000002');

select is(public.auto_suspend_overdue_mandates(), 1, 'auto-suspension : un seul mandat en retard concerné');
select is((select status_experts::text from public.experts where id = 'c0000000-0000-4000-8000-000000000001'), 'suspendu',
  'auto-suspension : l''expert qui n''a pas démarré le mandat pris sur la carte est suspendu');
select is((select status::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000001'), 'drop_pending',
  'auto-suspension : son mandat repart en liste de drop');
select isnt((select status_experts::text from public.experts where id = 'c0000000-0000-4000-8000-000000000002'), 'suspendu',
  'auto-suspension : une attribution manuelle ne déclenche pas la suspension');

-- ---------- Rappel de rendez-vous ----------
update public.mandates set selected_slot_at = now() + interval '1 hour' where id = 'e0000000-0000-4000-8000-000000000002';
select is(public.send_expert_rdv_reminders(), 1, 'rappel RDV : envoyé dans les 3 heures avant le créneau');
select is(public.send_expert_rdv_reminders(), 0, 'rappel RDV : une seule fois par mandat');
select is((select body from public.notifications where user_id = 'b0000000-0000-4000-8000-000000000004' and title = 'Rappel RDV'),
  'RDV TEST-RDFS à ' || to_char((now() + interval '1 hour') at time zone 'Europe/Paris', 'HH24"h"MI') || ' (78310 Coignières). Pensez à votre code d''identification.',
  'rappel RDV : heure de Paris et lieu dans le message');

-- ---------- Escalade de priorité ----------
update public.mandates set priority = 'high', created_at = now() - interval '5 hours' where id = 'e0000000-0000-4000-8000-000000000004';
update public.mandates set priority = 'medium', created_at = now() - interval '5 hours' where id = 'e0000000-0000-4000-8000-000000000003';
select lives_ok($$ select public.escalate_mandate_priority() $$, 'escalade : passage de la tâche');
select is((select priority::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), 'critical',
  'escalade : priorité élevée en attente depuis plus de 4 h -> critique');
select is((select priority::text from public.mandates where id = 'e0000000-0000-4000-8000-000000000003'), 'medium',
  'escalade : priorité moyenne en attente depuis 5 h -> inchangée (seuil 12 h)');

-- ---------- PDF figé remis à zéro à la réouverture ----------
update public.mandates set status = 'closed', closed_at = now(), frozen_pdf_path = 'test/e04.pdf' where id = 'e0000000-0000-4000-8000-000000000004';
update public.mandates set status = 'drop_pending' where id = 'e0000000-0000-4000-8000-000000000004';
select is((select frozen_pdf_path from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), null,
  'trg_mandate_unfreeze : un mandat rouvert devra refaire son PDF figé');

-- ---------- Super archivage ----------
-- TEST-B : archivé il y a 13 mois avec son PDF figé ; TEST-DRAFT : annulé il y a 13 mois sans PDF figé
update public.mandates set status = 'closed', closed_at = now() - interval '13 months', frozen_pdf_path = 'test/b.pdf'
 where id = 'e0000000-0000-4000-8000-000000000003';
update public.mandates set status = 'cancelled', closed_at = now() - interval '13 months', frozen_pdf_path = null
 where id = 'e0000000-0000-4000-8000-000000000004';
select lives_ok($$ select public.super_archive_run(12, true) $$, 'super archivage : simulation');
select is((select count(*)::int from public.mandate_records where id = 'e0000000-0000-4000-8000-000000000003'), 0,
  'super archivage : la simulation ne déplace rien');
select lives_ok($$ select public.super_archive_run(12, false) $$, 'super archivage : passage réel');
select is((select count(*)::int from public.mandate_records where id = 'e0000000-0000-4000-8000-000000000003'), 1,
  'super archivage : le mandat avec PDF figé passe dans l''historique');
select is((select count(*)::int from public.mandate_records where id = 'e0000000-0000-4000-8000-000000000004'), 0,
  'super archivage : jamais sans PDF figé');
select is((select count(*)::int from public.mandates where id = 'e0000000-0000-4000-8000-000000000004'), 1,
  'super archivage : le mandat sans PDF figé reste dans les archives');

-- ---------- Listes automatiques ----------
update public.experts set agreements = array['RDF'] where id = 'c0000000-0000-4000-8000-000000000001';
update public.experts set agreements = array['visio'] where id = 'c0000000-0000-4000-8000-000000000002';
select ok('c0000000-0000-4000-8000-000000000001'::uuid in (select public.expert_list_rule_members('agr_rdf'))
      and 'c0000000-0000-4000-8000-000000000002'::uuid not in (select public.expert_list_rule_members('agr_rdf')),
  'règle « agrément RDF » : seule Sophie, sans tenir compte de la casse');
insert into public.expert_lists (id, organization_id, name, auto_rule)
values ('f0000000-0000-4000-8000-0000000000f1', 'a0000000-0000-4000-8000-000000000001', 'Auto RDF', 'agr_rdf');
select lives_ok($$ select public.refresh_auto_expert_lists() $$, 'listes automatiques : mise à jour');
select is((select array_agg(expert_id) from public.expert_list_members where list_id = 'f0000000-0000-4000-8000-0000000000f1'),
  array['c0000000-0000-4000-8000-000000000001'::uuid], 'listes automatiques : les membres suivent la règle');

-- ---------- Indicateurs ----------
insert into public.rdf_reports (mandate_id, created_by, status)
values ('e0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000004', 'submitted');
select is((select count(*)::int from public.expert_performance_logs where expert_id = 'c0000000-0000-4000-8000-000000000002'
            and event_type = 'report_submitted'), 1, 'trg_kpi_on_rdf_report : l''envoi du rapport est compté');
select ok(exists (select 1 from public.expert_kpis where expert_id = 'c0000000-0000-4000-8000-000000000002'),
  'recalculate_expert_kpis : les compteurs de l''expert sont recalculés');

select * from finish();
rollback;
