-- Archives expert : le nombre de médias compte report_media (11/12/2026).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(1);
select tests.seed();
select tests.as_postgres();
update public.mandates set assigned_expert_id = 'c0000000-0000-4000-8000-000000000001'
 where id = 'e0000000-0000-4000-8000-000000000001';
insert into public.rdf_reports (mandate_id, submitted_at) values ('e0000000-0000-4000-8000-000000000001', now());
insert into public.report_media (mandate_id, expert_id, step, file_url, media_type)
values ('e0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 1, 'https://exemple.fr/a.jpg', 'image'),
       ('e0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 1, 'https://exemple.fr/b.jpg', 'image');
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select is((public.expert_archive_detail('e0000000-0000-4000-8000-000000000001')#>>'{kpi,nb_medias}')::int, 2,
  'archives : 2 médias comptés');
select * from finish();
rollback;
