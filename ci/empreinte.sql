-- Empreinte du schéma (comparaison dépôt / production, 18/12/2026).
-- Même requête des deux côtés : sur la production (empreinte enregistrée dans ci/empreinte_production.tsv)
-- et sur la base reconstruite par la CI. Une ligne par objet : type, nom, empreinte md5.
-- Les commentaires (--) et les espaces sont neutralisés dans le code des fonctions et des vues :
-- seule la logique compte. Lecture seule.
with norm as (
  select p.oid, p.oid::regprocedure::text as sig,
         regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g') as src
    from pg_proc p where p.pronamespace = 'public'::regnamespace
)
select 'fonction' as type, n.sig as nom,
       md5(n.src || '|' || p.prosecdef::text || '|' || p.provolatile::text || '|' || coalesce(array_to_string(p.proconfig, ','), '')
           || '|' || pg_get_function_result(p.oid)) as empreinte
  from norm n join pg_proc p on p.oid = n.oid
union all
select 'droits fonction', n.sig,
       has_function_privilege('anon', n.oid, 'execute')::text || has_function_privilege('authenticated', n.oid, 'execute')::text
       || has_function_privilege('public', n.oid, 'execute')::text
  from norm n
union all
select 'table', c.relname,
       md5(string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod) || ':' || a.attnotnull::text, ',' order by a.attname)
           || '|rls=' || c.relrowsecurity::text)
  from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
 where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
 group by c.relname, c.relrowsecurity
union all
select 'droits table', c.relname,
       has_table_privilege('anon', c.oid, 'select')::text || has_table_privilege('authenticated', c.oid, 'select')::text
       || has_table_privilege('authenticated', c.oid, 'insert')::text || has_table_privilege('authenticated', c.oid, 'update')::text
       || has_table_privilege('authenticated', c.oid, 'delete')::text
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v')
union all
select 'vue', c.relname,
       md5(regexp_replace(pg_get_viewdef(c.oid), '\s+', ' ', 'g') || '|' || coalesce(array_to_string(c.reloptions, ','), ''))
  from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'v'
union all
select 'règle RLS', schemaname || '.' || tablename || ' / ' || policyname,
       md5(cmd || '|' || roles::text || '|' || coalesce(qual, '') || '|' || coalesce(with_check, '') || '|' || permissive)
  from pg_policies where schemaname in ('public', 'storage')
union all
select 'déclencheur', c.relname || ' / ' || t.tgname, md5(pg_get_triggerdef(t.oid))
  from pg_trigger t join pg_class c on c.oid = t.tgrelid
 where not t.tgisinternal and c.relnamespace = 'public'::regnamespace
union all
select 'index', i.relname, md5(pg_get_indexdef(i.oid))
  from pg_class i join pg_index x on x.indexrelid = i.oid join pg_class c on c.oid = x.indrelid
 where c.relnamespace = 'public'::regnamespace
union all
select 'contrainte', c.relname || ' / ' || k.conname, md5(pg_get_constraintdef(k.oid))
  from pg_constraint k join pg_class c on c.oid = k.conrelid where c.relnamespace = 'public'::regnamespace
union all
select 'type énuméré', t.typname, md5(string_agg(e.enumlabel, ',' order by e.enumsortorder))
  from pg_type t join pg_enum e on e.enumtypid = t.oid where t.typnamespace = 'public'::regnamespace group by t.typname
union all
select 'espace de stockage', b.id, b.public::text from storage.buckets b
order by 1, 2;
