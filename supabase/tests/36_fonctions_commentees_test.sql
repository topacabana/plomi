-- Toutes les fonctions du schéma public (hors extensions) ont un commentaire en base.
begin;
select plan(2);

select is(
  (select count(*)::int
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
     left join pg_depend d on d.objid = p.oid and d.deptype = 'e'
    where n.nspname = 'public' and d.objid is null
      and coalesce(btrim(obj_description(p.oid, 'pg_proc')), '') = ''),
  0,
  'Chaque fonction du schéma public a un commentaire'
);

select ok(
  obj_description('public.transition_mandate_status(uuid,mandate_status,uuid,text,assignment_type,uuid[])'::regprocedure, 'pg_proc') like 'Machine à états%',
  'Le commentaire de la machine à états est bien posé'
);

select * from finish();
rollback;
