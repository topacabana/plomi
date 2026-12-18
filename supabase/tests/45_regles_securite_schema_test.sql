-- Règles de sécurité du schéma, vérifiées à chaque push (équivalent des alertes « advisors » de Supabase).
-- Toute nouvelle table, vue ou fonction qui ne respecte pas ces règles fait échouer la CI.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(9);
select tests.seed();

-- Fonctions du schéma public (hors extensions)
create temp table fn as
select p.oid, p.proname, p.prosecdef, p.proconfig, p.prorettype
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  left join pg_depend d on d.objid = p.oid and d.deptype = 'e'
 where n.nspname = 'public' and d.objid is null;

select is((select coalesce(string_agg(proname, ', ' order by proname), '') from fn
            where not exists (select 1 from unnest(coalesce(proconfig, '{}')) c where c like 'search_path=%')), '',
  'chaque fonction fixe son search_path (pas de détournement par un schéma piégé)');

select is((select coalesce(string_agg(proname, ', ' order by proname), '') from fn
            where prosecdef and has_function_privilege('anon', oid, 'execute')), '',
  'aucune fonction SECURITY DEFINER n''est exécutable par un visiteur non connecté');

select is((select coalesce(string_agg(proname, ', ' order by proname), '') from fn
            where prorettype in ('trigger'::regtype, 'event_trigger'::regtype)
              and (has_function_privilege('anon', oid, 'execute') or has_function_privilege('authenticated', oid, 'execute'))
              and prosecdef), '',
  'les déclencheurs SECURITY DEFINER ne sont pas appelables en RPC');

-- Vues : seules ces quatre vues s'exécutent avec les droits du propriétaire, et chacune filtre elle-même sur l'utilisateur
select is((select coalesce(string_agg(c.relname, ', ' order by c.relname), '') from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind = 'v'
              and not coalesce((select option_value = 'true' from pg_options_to_table(c.reloptions) where option_name = 'security_invoker'), false)),
  'available_mandates_for_expert, experts_with_profiles, mandate_history, vw_expert_kpis_dashboard',
  'vues SECURITY DEFINER : uniquement les quatre vues qui filtrent sur l''utilisateur connecté');

select ok((select bool_and(pg_get_viewdef(c.oid) ~ '(auth\.uid\(\)|is_manager\(\)|current_user_organization_id\(\))')
             from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'v'
              and c.relname in ('available_mandates_for_expert', 'experts_with_profiles', 'mandate_history', 'vw_expert_kpis_dashboard')),
  'chaque vue SECURITY DEFINER contient son propre filtre sur l''utilisateur');

-- Tables
select is((select coalesce(string_agg(c.relname, ', ' order by c.relname), '') from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
              and not exists (select 1 from pg_constraint k where k.conrelid = c.oid and k.contype = 'p')), '',
  'chaque table a une clé primaire');

select is((select count(*)::int from pg_constraint k
            where k.contype = 'f' and k.connamespace = 'public'::regnamespace
              and not exists (select 1 from pg_index i where i.indrelid = k.conrelid
                               and (i.indkey::int2[])[0:cardinality(k.conkey) - 1] @> k.conkey)), 0,
  'chaque clé étrangère est indexée');

select is((select coalesce(string_agg(c.relname, ', ' order by c.relname), '') from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
              and exists (select 1 from pg_class c2 where c2.oid = c.oid and not c2.relrowsecurity)), '',
  'la sécurité au niveau des lignes (RLS) est active sur chaque table');

-- Visiteur non connecté : il ne lit que les listes de référence (types de pièces, de murs…), jamais une donnée métier
create temp table vis_anon(t text, n bigint);
grant insert on vis_anon to anon;
do $$
declare r record; n bigint;
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  for r in select c.relname from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v')
              and has_table_privilege('anon', c.oid, 'select') loop
    begin
      execute 'set local role anon';
      execute format('select count(*) from public.%I', r.relname) into n;
      execute 'reset role';
    exception when others then
      execute 'reset role'; n := 0;   -- accès refusé = rien de lisible
    end;
    if n > 0 then insert into vis_anon values (r.relname, n); end if;
  end loop;
end $$;
select is((select coalesce(string_agg(t, ', ' order by t), '') from vis_anon
            where t not in ('appliance_types', 'defect_types', 'deterioration_values', 'expert_profiles', 'installation_types',
                            'mandate_types', 'prerequisite_types', 'room_types', 'surface_types', 'wall_types', 'cgu_versions')), '',
  'un visiteur non connecté ne lit aucune donnée métier (seulement les listes de référence)');

select * from finish();
rollback;
