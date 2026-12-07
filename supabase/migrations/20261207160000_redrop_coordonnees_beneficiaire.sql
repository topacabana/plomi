-- Fenêtre de redrop : coordonnées du bénéficiaire (pour l'appeler et convenir des créneaux)
-- ajoutées au résultat de manager_rdfs_links (clé « beneficiary »).
create or replace function public.manager_rdfs_links(p_mandate_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $$
declare
  v_org uuid := public.current_user_organization_id();
  v_m public.mandates%rowtype;
  v_parent jsonb; v_child jsonb; v_reason text; v_experts jsonb;
  v_rparent jsonb; v_rchild jsonb; v_rreason text; v_lists jsonb; v_has_email boolean; v_benef jsonb;
  v_parent_count int;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  select * into v_m from public.mandates where id = p_mandate_id and insurance_org_id = v_org;
  if not found then raise exception 'Mandat introuvable dans votre organisation'; end if;

  select coalesce(p.redrop_count, 0) into v_parent_count from public.mandates p where p.id = v_m.parent_mandate_id;

  -- RDF → RDFS
  if v_m.parent_mandate_id is not null and coalesce(v_m.redrop_count, 0) <= coalesce(v_parent_count, 0) then
    select jsonb_build_object('id', p.id, 'reference', p.reference, 'status', p.status)
      into v_parent from public.mandates p where p.id = v_m.parent_mandate_id and p.insurance_org_id = v_org;
  end if;
  select jsonb_build_object('id', c.id, 'reference', c.reference, 'status', c.status)
    into v_child from public.mandates c
   where c.parent_mandate_id = v_m.id and c.status <> 'cancelled' and c.insurance_org_id = v_org
     and coalesce(c.redrop_count, 0) <= coalesce(v_m.redrop_count, 0)
   order by c.created_at desc limit 1;

  -- Redrop
  if v_m.parent_mandate_id is not null and coalesce(v_m.redrop_count, 0) > coalesce(v_parent_count, 0) then
    select jsonb_build_object('id', p.id, 'reference', p.reference, 'status', p.status)
      into v_rparent from public.mandates p where p.id = v_m.parent_mandate_id and p.insurance_org_id = v_org;
  end if;
  select jsonb_build_object('id', c.id, 'reference', c.reference, 'status', c.status)
    into v_rchild from public.mandates c
   where c.parent_mandate_id = v_m.id and c.insurance_org_id = v_org
     and coalesce(c.redrop_count, 0) > coalesce(v_m.redrop_count, 0)
   order by c.created_at desc limit 1;

  v_reason := case
    when v_m.mandate_type::text <> 'rdf' then 'Seul un mandat RDF peut donner lieu à un RDFS.'
    when v_child is not null then 'Un RDFS existe déjà pour ce dossier.'
    when not exists (select 1 from public.rdf_reports r where r.mandate_id = v_m.id and r.status in ('submitted','validated') and r.rejected_at is null)
      then 'Le rapport RDF doit d''abord être reçu.'
    else null end;

  v_rreason := case
    when v_m.status <> 'waiting_report' then 'Le redrop se fait sur un mandat en attente de rapport.'
    when not exists (select 1 from public.rdf_reports r where r.mandate_id = v_m.id and r.status in ('submitted', 'completed', 'validated') and r.rejected_at is null)
     and not exists (select 1 from public.investigation_reports i where i.mandate_id = v_m.id and i.status::text in ('transmis', 'en_attente', 'accepter'))
      then 'Aucun rapport reçu pour ce mandat.'
    else null end;

  select coalesce(jsonb_agg(jsonb_build_object('value', e.id,
           'label', concat_ws(' ', e.first_name, e.last_name) || coalesce(' — ' || nullif(e.company_name, ''), ''))
           order by e.last_name, e.first_name), '[]'::jsonb)
    into v_experts
    from public.experts e
    join public.org_experts oe on oe.expert_id = e.id and oe.organization_id = v_org
   where coalesce(e.status_experts::text, 'new') <> 'suspendu'
     and not exists (select 1 from public.cgu_versions cv where cv.is_current and e.cgu_version is distinct from cv.version);

  select coalesce(jsonb_agg(jsonb_build_object('value', l.id, 'label', l.name) order by l.name), '[]'::jsonb)
    into v_lists from public.expert_lists l where l.organization_id = v_org and l.is_active;

  select coalesce(nullif(btrim(b.email), '') is not null, false),
         jsonb_build_object('name', nullif(btrim(concat_ws(' ', b.first_name, b.last_name)), ''),
                            'mobile_phone', nullif(btrim(b.mobile_phone), ''), 'landline_phone', nullif(btrim(b.landline_phone), ''),
                            'email', nullif(btrim(b.email), ''),
                            'address', concat_ws(', ', v_m.address_line_1, nullif(v_m.address_line_2, ''), nullif(concat_ws(' ', v_m.postal_code, v_m.city), '')),
                            'secondary_contact', nullif(btrim(concat_ws(' ', v_m.secondary_contact_first_name, v_m.secondary_contact_last_name)), ''),
                            'secondary_phone', coalesce(nullif(btrim(v_m.secondary_contact_mobile), ''), nullif(btrim(v_m.secondary_contact_phone), '')))
    into v_has_email, v_benef
    from public.beneficiaries b where b.id = v_m.beneficiary_id;

  return jsonb_build_object('can_create', v_reason is null, 'reason', v_reason,
                            'parent', v_parent, 'child', v_child, 'experts', v_experts,
                            'redrop', jsonb_build_object('can', v_rreason is null, 'reason', v_rreason,
                                                         'assigned_expert_id', v_m.assigned_expert_id),
                            'redrop_parent', v_rparent, 'redrop_child', v_rchild,
                            'lists', v_lists, 'has_email', coalesce(v_has_email, false), 'beneficiary', v_benef);
end $$;
