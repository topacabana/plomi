-- Règles d'accès aux fichiers (espace « documents », privé) : qui lit quoi, qui peut déposer où (18/12/2026).
-- Chemins : rapports/<mandat>/..., exports/<utilisateur>/..., archives/<organisation>/...
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(14);
select tests.seed();

-- Sophie est affectée au mandat e02 (organisation A)
update public.mandates set assigned_expert_id = 'c0000000-0000-4000-8000-000000000001'
 where id = 'e0000000-0000-4000-8000-000000000002';

insert into storage.objects (bucket_id, name, owner, owner_id) values
  ('documents', 'rapports/e0000000-0000-4000-8000-000000000002/medias/photo.jpg', 'b0000000-0000-4000-8000-000000000003', 'b0000000-0000-4000-8000-000000000003'),
  ('documents', 'rapports/e0000000-0000-4000-8000-000000000002/rapport.pdf', null, null),
  ('documents', 'exports/b0000000-0000-4000-8000-000000000001/export.csv', null, null),
  ('documents', 'archives/a0000000-0000-4000-8000-000000000001/2026.zip', null, null);

create function pg_temp.vus(p_user uuid) returns text language plpgsql as $f$
declare r text;
begin
  perform tests.as_user(p_user);
  select coalesce(string_agg(split_part(name, '/', 1) || '/' || split_part(name, '/', array_length(string_to_array(name, '/'), 1)), ', ' order by name), '')
    into r from storage.objects where bucket_id = 'documents';
  perform tests.as_postgres();
  return r;
end $f$;

-- Lecture
select is(pg_temp.vus('b0000000-0000-4000-8000-000000000001'),
  'archives/2026.zip, exports/export.csv, rapports/photo.jpg, rapports/rapport.pdf',
  'gestionnaire A : archives de son organisation, ses exports, les fichiers des mandats de son organisation');
select is(pg_temp.vus('b0000000-0000-4000-8000-000000000002'), '',
  'gestionnaire B : aucun fichier de l''organisation A');
select is(pg_temp.vus('b0000000-0000-4000-8000-000000000003'), 'rapports/photo.jpg',
  'expert auteur : uniquement ses propres photos');
select is(pg_temp.vus('b0000000-0000-4000-8000-000000000004'), '',
  'autre expert : aucun fichier');

-- Un visiteur non connecté ne lit rien
set local role anon;
select is((select count(*) from storage.objects where bucket_id = 'documents'), 0::bigint, 'visiteur non connecté : aucun fichier');
reset role;

-- Dépôt de photos
select tests.as_user('b0000000-0000-4000-8000-000000000003');
select lives_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('documents',
  'rapports/e0000000-0000-4000-8000-000000000002/medias/p2.jpg', auth.uid(), auth.uid()::text)$$,
  'l''expert affecté dépose une photo dans le dossier de son mandat');
select throws_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('documents',
  'rapports/e0000000-0000-4000-8000-000000000001/medias/p3.jpg', auth.uid(), auth.uid()::text)$$,
  '42501', null, 'l''expert ne dépose rien dans le dossier d''un mandat qui ne lui est pas affecté');
select throws_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('documents',
  'archives/a0000000-0000-4000-8000-000000000001/x.zip', auth.uid(), auth.uid()::text)$$,
  '42501', null, 'l''expert ne dépose rien dans les archives');
select tests.as_postgres();

select tests.as_user('b0000000-0000-4000-8000-000000000004');
select throws_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('documents',
  'rapports/e0000000-0000-4000-8000-000000000002/medias/intrus.jpg', auth.uid(), auth.uid()::text)$$,
  '42501', null, 'un autre expert ne dépose rien dans le dossier du mandat de Sophie');
update storage.objects set metadata = '{"x":1}' where name like 'rapports/%photo.jpg';
select tests.as_postgres();
select is((select metadata from storage.objects where name like 'rapports/%photo.jpg'), null, 'un autre expert ne remplace pas la photo de Sophie');
select tests.as_postgres();

select tests.as_user('b0000000-0000-4000-8000-000000000001');
select throws_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('documents',
  'rapports/e0000000-0000-4000-8000-000000000002/medias/g.jpg', auth.uid(), auth.uid()::text)$$,
  '42501', null, 'un gestionnaire ne dépose pas de photo de rapport');
select tests.as_postgres();

-- Logos d'assureurs : un gestionnaire dépose dans le dossier de son organisation, pas d'une autre
select tests.as_user('b0000000-0000-4000-8000-000000000002');
select lives_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('insurer-logos',
  'a0000000-0000-4000-8000-000000000002/logo.png', auth.uid(), auth.uid()::text)$$,
  'gestionnaire B : logo d''assureur dans le dossier de son organisation');
select throws_ok($$insert into storage.objects (bucket_id, name, owner, owner_id) values ('insurer-logos',
  'a0000000-0000-4000-8000-000000000001/logo.png', auth.uid(), auth.uid()::text)$$,
  '42501', null, 'gestionnaire B : pas de logo dans le dossier de l''organisation A');
select tests.as_postgres();

select is((select string_agg(id || ':' || public, ', ' order by id) from storage.buckets
            where id in ('documents', 'insurer-logos', 'organization-logos')),
  'documents:false, insurer-logos:true, organization-logos:true', 'les trois espaces existent, seul « documents » est privé');

select * from finish();
rollback;
