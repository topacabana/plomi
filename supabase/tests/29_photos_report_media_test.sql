-- Photos comptées dans report_media (11/12/2026) : complétude d'un rapport RDF.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(3);
select tests.seed();
select tests.as_postgres();
update public.mandates set mandate_type = 'rdf', assigned_expert_id = 'c0000000-0000-4000-8000-000000000001'
 where id = 'e0000000-0000-4000-8000-000000000001';
insert into public.rdf_reports (id, mandate_id, submitted_at, rapport_conclusions, preconisations_reserves, hypotheses)
values ('f0000000-0000-4000-8000-0000000000a1', 'e0000000-0000-4000-8000-000000000001', now(), 'Conclusion', 'Aucune', array['H1']);
insert into public.rdf_report_rooms (report_id, mandate_id, step, position, room, commentaire, infiltration)
values ('f0000000-0000-4000-8000-0000000000a1', 'e0000000-0000-4000-8000-000000000001', 1, 1, 'Cuisine', 'Trace au plafond', true);

select ok(not public.report_is_complete('f0000000-0000-4000-8000-0000000000a1'), 'pièce sans photo : rapport incomplet');

insert into public.report_media (mandate_id, expert_id, step, room, file_url, media_type)
values ('e0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 1, 'cuisine', 'https://exemple.fr/a.jpg', 'photo');
select ok(public.report_is_complete('f0000000-0000-4000-8000-0000000000a1'), 'pièce avec une photo (casse ignorée) : rapport complet');

select ok(position('rr.photos' in pg_get_functiondef('public.kpi_report(date,date,text,uuid[],text[])'::regprocedure)) = 0,
  'KPI : plus de lecture de l''ancien tableau de photos');
select * from finish();
rollback;
