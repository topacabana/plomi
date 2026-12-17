begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(1);
select diag(string_agg('EMPREINTE ' || p.oid::regprocedure::text || ' ' || md5(pg_get_functiondef(p.oid)), E'\n' order by 1))
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
left join pg_depend d on d.objid=p.oid and d.deptype='e'
where n.nspname='public' and d.objid is null and p.prokind in ('f','p');
select pass('empreintes');
select * from finish();
rollback;
