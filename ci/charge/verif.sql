-- Test de charge T08 : contrôle de cohérence après la course aux 10 mandats disputés.
\set ON_ERROR_STOP on
\pset footer off
select reference,
       status::text as statut,
       (assigned_expert_id is not null) as attribue,
       (select count(*) from public.mandate_assignments a where a.mandate_id = m.id and a.status = 'accepted') as attributions_acceptees
  from public.mandates m where reference like 'CHARGE-D%' order by reference;

select 'Mandats disputés attribués une seule fois : '
       || count(*) filter (where status = 'assigned' and (select count(*) from public.mandate_assignments a
                                                          where a.mandate_id = m.id and a.status = 'accepted') = 1)
       || ' / 10' as bilan
  from public.mandates m where reference like 'CHARGE-D%';

select 'Experts avec plus d''un mandat attribué : '
       || count(*) as bilan
  from (select assigned_expert_id from public.mandates where reference like 'CHARGE-%' and status = 'assigned'
        group by 1 having count(*) > 1) x;

do $$
begin
  if (select count(*) from public.mandates m where reference like 'CHARGE-D%' and status = 'assigned'
        and (select count(*) from public.mandate_assignments a where a.mandate_id = m.id and a.status = 'accepted') = 1) <> 10
     or exists (select 1 from public.mandates where reference like 'CHARGE-%' and status = 'assigned'
                 group by assigned_expert_id having count(*) > 1) then
    raise exception 'Incohérence après la course : un mandat disputé a été attribué zéro ou plusieurs fois';
  end if;
end $$;
