-- Cloisonnement vérifié table par table (18/12/2026).
-- L'organisation A produit des données dans un maximum de tables (drop ciblé, attribution, rapport, commentaire,
-- verrou, assureur, import, RGPD, PLO, favoris…). Puis chaque table et chaque vue lisible par un compte connecté est
-- interrogée : par le gestionnaire de l'organisation B (rien de A ne doit apparaître), puis par un second expert
-- (rien de ce qui appartient au premier). La règle d'appartenance est déduite des colonnes de chaque table :
-- organization_id, insurance_org_id, mandate_id, beneficiary_id, list_id, user_id, expert_id.
-- Une nouvelle table sans règle RLS correcte fait échouer ce test sans qu'on ait à l'y ajouter.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(6);
select tests.seed();

-- ---------- Données de l'organisation A ----------
update public.experts set cgu_version = (select version from public.cgu_versions where is_current), cgu_accepted_at = now()
 where id = 'c0000000-0000-4000-8000-000000000002';
insert into public.expert_lists (id, organization_id, name) values
  ('f0000000-0000-4000-8000-0000000004a1', 'a0000000-0000-4000-8000-000000000001', 'Liste A');
insert into public.expert_list_members (list_id, expert_id) values
  ('f0000000-0000-4000-8000-0000000004a1', 'c0000000-0000-4000-8000-000000000001');
insert into public.insurers (id, organization_id, name) values
  ('70000000-0000-4000-8000-0000000004a1', 'a0000000-0000-4000-8000-000000000001', 'Assureur A');

select tests.as_user('b0000000-0000-4000-8000-000000000001');   -- gestionnaire A (superviseur)
do $$ begin
  perform public.drop_mandate('e0000000-0000-4000-8000-000000000001', array['f0000000-0000-4000-8000-0000000004a1']::uuid[]);
  perform public.manual_assign_mandates('[{"mandate_id":"e0000000-0000-4000-8000-000000000002","expert_id":"c0000000-0000-4000-8000-000000000001"}]');
  perform public.manager_mandate_comment_add('e0000000-0000-4000-8000-000000000004', 'Commentaire de A');
  perform public.lock_mandates(array['e0000000-0000-4000-8000-000000000004']::uuid[]);
  perform public.mandate_import_start('70000000-0000-4000-8000-0000000004a1', 'import-a.csv', 1);
  perform public.rgpd_request_add('acces', 'J.M.', 'email', current_date);
  perform public.toggle_kpi_favorite((public.kpi_catalog()->0->>'code'));
  perform public.plo_select(0, 0, 0, 0, true, null);
end $$;
select tests.as_postgres();
insert into public.rdf_reports (mandate_id, created_by, status, submitted_at)
values ('e0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000003', 'submitted', now());
insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
values ('b0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000004', 'status_change', 'Note A', 'Pour le gestionnaire A',
        'in_app', false, now(), 'mandate', 'e0000000-0000-4000-8000-000000000004', 'dashboard');

-- Le premier expert (Sophie) produit ses propres données
select tests.as_user('b0000000-0000-4000-8000-000000000003');
do $$ begin
  perform public.expert_engage_mandate('e0000000-0000-4000-8000-000000000002');
  perform public.log_expert_archive_filters('{"type":"rdf"}');
end $$;
select tests.as_postgres();

-- Références de A pour la règle d'appartenance
create temp table ref_m as select id from public.mandates where insurance_org_id = 'a0000000-0000-4000-8000-000000000001';
create temp table ref_b as select id from public.beneficiaries where organization_id = 'a0000000-0000-4000-8000-000000000001';
create temp table ref_l as select id from public.expert_lists where organization_id = 'a0000000-0000-4000-8000-000000000001';
create temp table ref_u as select id from public.user_profiles where organization_id = 'a0000000-0000-4000-8000-000000000001';
grant select on ref_m, ref_b, ref_l, ref_u to authenticated;
create temp table fuites(lecteur text, objet text, n bigint);
create temp table couverture(lecteur text, objet text);

-- Lit chaque table / vue sous l'identité donnée ; compte les lignes qui appartiennent à l'autre partie
create function pg_temp.controle(p_lecteur text, p_user uuid, p_expert uuid) returns void language plpgsql as $f$
declare r record; n bigint; q text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  for r in
    select c.relname,
           (select array_agg(column_name::text) from information_schema.columns ic
             where ic.table_schema = 'public' and ic.table_name = c.relname
               and column_name in ('organization_id', 'insurance_org_id', 'mandate_id', 'beneficiary_id', 'list_id', 'user_id', 'expert_id')) cols
      from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v')
       and has_table_privilege('authenticated', c.oid, 'select')
  loop
    continue when r.cols is null;
    if p_expert is null then   -- lecteur = gestionnaire B : rien de l'organisation A
      q := 'select count(*) from public.' || quote_ident(r.relname) || ' x where false'
        || case when 'organization_id' = any(r.cols) then ' or x.organization_id = ''a0000000-0000-4000-8000-000000000001''' else '' end
        || case when 'insurance_org_id' = any(r.cols) then ' or x.insurance_org_id = ''a0000000-0000-4000-8000-000000000001''' else '' end
        || case when 'mandate_id' = any(r.cols) then ' or x.mandate_id in (select id from pg_temp.ref_m)' else '' end
        || case when 'beneficiary_id' = any(r.cols) then ' or x.beneficiary_id in (select id from pg_temp.ref_b)' else '' end
        || case when 'list_id' = any(r.cols) then ' or x.list_id in (select id from pg_temp.ref_l)' else '' end
        || case when 'user_id' = any(r.cols) then ' or x.user_id in (select id from pg_temp.ref_u)' else '' end;
    else                       -- lecteur = second expert : rien qui appartienne à un autre expert ou utilisateur
      continue when not ('user_id' = any(r.cols) or 'expert_id' = any(r.cols));
      q := 'select count(*) from public.' || quote_ident(r.relname) || ' x where false'
        || case when 'expert_id' = any(r.cols) then ' or x.expert_id <> ''' || p_expert || '''' else '' end
        || case when 'user_id' = any(r.cols) then ' or x.user_id <> ''' || p_user || '''' else '' end;
    end if;
    begin
      execute 'set local role authenticated';
      execute q into n;
      execute 'reset role';
    exception when insufficient_privilege then
      execute 'reset role'; n := 0;
    end;
    insert into pg_temp.couverture values (p_lecteur, r.relname);
    if n > 0 then insert into pg_temp.fuites values (p_lecteur, r.relname, n); end if;
  end loop;
end $f$;

select pg_temp.controle('gestionnaire B', 'b0000000-0000-4000-8000-000000000002', null);
select pg_temp.controle('expert Thierry', 'b0000000-0000-4000-8000-000000000004', 'c0000000-0000-4000-8000-000000000002');

-- Les données de A existent bien (sinon le contrôle ne prouverait rien)
select is((select string_agg(t, ', ' order by t) from (values
   ('expert_performance_logs', (select count(*) from public.expert_performance_logs where mandate_id in (select id from ref_m))),
   ('mandate_locks', (select count(*) from public.mandate_locks where mandate_id in (select id from ref_m))),
   ('notifications', (select count(*) from public.notifications where user_id in (select id from ref_u))),
   ('rgpd_requests', (select count(*) from public.rgpd_requests where organization_id = 'a0000000-0000-4000-8000-000000000001'))) v(t, n)
   where n = 0), null, 'jeu de données : l''organisation A a des lignes dans les tables contrôlées');
select ok((select count(distinct objet) from couverture where lecteur = 'gestionnaire B') >= 30,
  'au moins 30 tables et vues contrôlées pour le gestionnaire B');
select is((select coalesce(string_agg(objet || ' (' || n || ')', ', ' order by objet), '') from fuites where lecteur = 'gestionnaire B'), '',
  'gestionnaire B : aucune ligne de l''organisation A visible, dans aucune table ni vue');
select ok((select count(distinct objet) from couverture where lecteur = 'expert Thierry') >= 10,
  'au moins 10 tables et vues contrôlées pour le second expert');
select is((select coalesce(string_agg(objet || ' (' || n || ')', ', ' order by objet), '') from fuites where lecteur = 'expert Thierry'), '',
  'second expert : aucune ligne d''un autre expert ou utilisateur visible');
select is((select string_agg(objet, ', ' order by objet) from couverture where lecteur = 'gestionnaire B'
            and objet in ('expert_performance_logs', 'mandate_locks')),
  'expert_performance_logs, mandate_locks', 'les deux tables corrigées le 18/12/2026 font partie du contrôle');

select * from finish();
rollback;
