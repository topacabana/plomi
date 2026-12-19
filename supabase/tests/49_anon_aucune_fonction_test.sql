-- 19/12/2026 : le rôle anon (visiteur non connecté) ne peut exécuter aucune fonction du schéma public,
-- et les rôles connectés gardent les utilitaires dont les écrans ont besoin.
begin;
select plan(4);

select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')),
  0, 'anon : aucune fonction exécutable dans public');

select ok(has_function_privilege('authenticated', 'public.normalize_phone(text)', 'execute'),
  'authenticated : normalize_phone reste exécutable');
select ok(has_function_privilege('authenticated', 'public.search_match(text, text)', 'execute'),
  'authenticated : search_match reste exécutable');
select is(public.normalize_phone('06 12 34 56 78'), public.normalize_phone('0612345678'),
  'normalize_phone fonctionne toujours (appel en propriétaire)');

select * from finish();
rollback;
