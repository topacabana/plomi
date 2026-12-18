-- Lot I : fonctions qui alimentent les pages de lecture (tableau de bord, archives, historique, recherche,
-- couverture, menus, préremplissage, notifications) — 18/12/2026.
-- Chaque page est appelée par le gestionnaire de l'organisation B : sa réponse ne doit contenir aucune trace de
-- l'organisation A (identifiants de mandats, références, nom du bénéficiaire). Les pages réservées aux gestionnaires
-- sont refusées à un expert. Le gestionnaire A, lui, retrouve bien ses données (sinon le test ne prouverait rien).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(12);
select tests.seed();

-- Organisation A : un mandat clôturé pour peupler archives et historique, une notification pour son gestionnaire
select tests.as_postgres();
update public.mandates set status = 'closed', closed_at = now() - interval '2 days'
 where id = 'e0000000-0000-4000-8000-000000000001';
insert into public.notifications (user_id, mandate_id, type, title, body, channel, is_read, sent_at, entity_type, entity_id, target_type)
values ('b0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000002', 'status_change', 'Note A', 'Pour A',
        'in_app', false, now(), 'mandate', 'e0000000-0000-4000-8000-000000000002', 'dashboard');

create temp table appels(lecteur text, page text, sortie text, erreur text);
grant all on appels to authenticated;

-- Appelle une page sous une identité ; garde la réponse (texte) ou le code d'erreur
create function pg_temp.appel(p_lecteur text, p_user uuid, p_page text) returns void language plpgsql as $f$
declare r text;
begin
  perform tests.as_user(p_user);
  begin
    execute 'select (' || p_page || ')::text' into r;
    insert into pg_temp.appels values (p_lecteur, p_page, coalesce(r, ''), null);
  exception when others then
    insert into pg_temp.appels values (p_lecteur, p_page, null, sqlstate);
  end;
  perform tests.as_postgres();
end $f$;

create temp table pages(page text);
insert into pages values
  ('public.manager_dashboard()'),
  ('public.archives_page()'),
  ('public.archives_page(p_search => ''Martin'')'),
  ('public.archives_page(p_quick => ''closed'')'),
  ('public.history_search()'),
  ('public.history_search(''TEST'')'),
  ('public.history_pdf_link(''e0000000-0000-4000-8000-000000000001'')'),
  ('to_jsonb(public.search_mandates(''TEST''))'),
  ('to_jsonb(public.search_mandates(''Martin''))'),
  ('to_jsonb(public.search_experts(''''))'),
  ('public.coverage_dashboard()'),
  ('public.coverage_growth()'),
  ('public.experts_menu_list()'),
  ('public.insurers_list()'),
  ('public.manager_mandate_logos()'),
  ('public.manager_mandate_prefill(''e0000000-0000-4000-8000-000000000001'')'),
  ('public.manager_mandate_prefill(''e0000000-0000-4000-8000-000000000004'')'),
  ('public.mandate_destructive_consents(''e0000000-0000-4000-8000-000000000002'')'),
  ('public.expert_has_assignment(''e0000000-0000-4000-8000-000000000002'')'),
  ('public.mark_all_notifications_read()'),
  ('public.mark_my_notifications_read()'),
  ('(select jsonb_agg(s) from public.plo_expert_scores_org(''a0000000-0000-4000-8000-000000000001'') s)');

select pg_temp.appel('gestionnaire A', 'b0000000-0000-4000-8000-000000000001', page) from pages;
update public.notifications set is_read = false where title = 'Note A';  -- A vient de tout marquer comme lu
select pg_temp.appel('gestionnaire B', 'b0000000-0000-4000-8000-000000000002', page) from pages;
select pg_temp.appel('expert', 'b0000000-0000-4000-8000-000000000003', page) from pages;

-- 1. Le jeu de données est visible par son propriétaire
select ok((select sortie from appels where lecteur = 'gestionnaire A' and page = 'to_jsonb(public.search_mandates(''TEST''))')
          like '%e0000000-0000-4000-8000-000000000002%',
  'gestionnaire A : la recherche retrouve ses mandats');
select ok((select sortie from appels where lecteur = 'gestionnaire A' and page = 'public.archives_page()') like '%TEST-RDF%',
  'gestionnaire A : son mandat clôturé apparaît dans les archives');
select ok((select sortie from appels where lecteur = 'gestionnaire A' and page = 'public.manager_mandate_prefill(''e0000000-0000-4000-8000-000000000004'')') is not null,
  'gestionnaire A : le préremplissage de son brouillon fonctionne');

-- 2. Le gestionnaire B n'obtient rien de l'organisation A, quelle que soit la page
select is((select string_agg(page, ' | ' order by page) from appels
            where lecteur = 'gestionnaire B'
              and (sortie ~ 'TEST-RDF|TEST-DRAFT|Martin|e0000000-0000-4000-8000-00000000000[124]|d0000000-0000-4000-8000-000000000001')),
  null, 'gestionnaire B : aucune page ne renvoie de donnée de l''organisation A');
select ok((select count(*) from appels where lecteur = 'gestionnaire B' and erreur is null) >= 12,
  'gestionnaire B : la plupart des pages répondent (le contrôle porte sur de vraies réponses)');
select ok((select erreur from appels where lecteur = 'gestionnaire B' and page = 'public.manager_dashboard()') is null
      and (select erreur from appels where lecteur = 'gestionnaire B' and page = 'to_jsonb(public.search_mandates(''TEST''))') is null,
  'gestionnaire B : son tableau de bord et sa recherche fonctionnent');
select is((select erreur is not null or sortie in ('', 'null', '{}') from appels
            where lecteur = 'gestionnaire B' and page = 'public.manager_mandate_prefill(''e0000000-0000-4000-8000-000000000004'')'),
  true, 'gestionnaire B : pas de préremplissage du brouillon d''une autre organisation');
select is((select erreur from appels where lecteur = 'gestionnaire B'
            and page = '(select jsonb_agg(s) from public.plo_expert_scores_org(''a0000000-0000-4000-8000-000000000001'') s)'),
  '42501', 'les scores PLO d''une organisation ne sont pas appelables directement');

-- 3. Les notifications de A ne sont pas touchées par B
select is((select is_read from public.notifications where title = 'Note A'), false,
  '« tout marquer comme lu » du gestionnaire B ne touche pas les notifications de A');

-- 4. Pages réservées aux gestionnaires : refusées à un expert
select is((select string_agg(page, ' | ' order by page) from appels
            where lecteur = 'expert' and erreur is null and sortie not in ('', 'null', '[]', '{}')
              and page in ('public.manager_dashboard()', 'public.archives_page()', 'public.history_search()',
                           'public.coverage_dashboard()', 'public.coverage_growth()', 'public.insurers_list()',
                           'public.experts_menu_list()', 'public.manager_mandate_logos()')),
  null, 'expert : les pages des gestionnaires lui sont refusées');
select is((select string_agg(page, ' | ' order by page) from appels
            where lecteur = 'expert' and sortie ~ 'Martin|TEST-DRAFT|e0000000-0000-4000-8000-000000000004'),
  null, 'expert : aucune page ne lui livre le bénéficiaire ou le brouillon de l''organisation');

-- 5. Aucune de ces fonctions n'est appelable sans être connecté
select is((select string_agg(p.proname, ', ' order by p.proname) from pg_proc p
            where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
              and p.proname in ('manager_dashboard', 'archives_page', 'history_search', 'history_pdf_link', 'search_mandates',
                                'search_experts', 'coverage_dashboard', 'coverage_growth', 'experts_menu_list', 'insurers_list',
                                'manager_mandate_logos', 'manager_mandate_prefill', 'mandate_destructive_consents',
                                'expert_has_assignment', 'mark_all_notifications_read', 'mark_my_notifications_read',
                                'plo_expert_scores_org')),
  null, 'visiteur non connecté : aucune page de lecture appelable');

select diag('expert, experts_menu_list : ' || coalesce((select coalesce(sortie, erreur) from appels where lecteur = 'expert' and page = 'public.experts_menu_list()'), '?'));
select diag('expert, insurers_list : ' || coalesce((select coalesce(sortie, erreur) from appels where lecteur = 'expert' and page = 'public.insurers_list()'), '?'));
select * from finish();
rollback;
