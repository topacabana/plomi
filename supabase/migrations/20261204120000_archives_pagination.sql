-- Pagination serveur de la page Archives (gestionnaire)
-- Problème : la collection main_list_Archives charge TOUTES les archives de l'organisation
-- (30 000 mandats au bout de 2 ans) puis filtre dans le navigateur.
-- Solution : une fonction SECURITY INVOKER (la RLS de mandates s'applique avec le jeton
-- du gestionnaire) qui filtre, compte et renvoie une seule page.

-- Index couvrant le tri de la page (organisation + étape + date de clôture)
create index if not exists mandates_archives_page_idx
  on public.mandates (insurance_org_id, workflow_stage, closed_at desc nulls last, created_at desc);

-- Condition « pastille de filtre rapide » (mêmes règles que la formule quickFilterMatch)
create or replace function public.archives_quick_match(
  p_status text, p_closure text, p_type text, p_ref_date timestamptz, p_key text)
returns boolean
language sql
stable
set search_path to 'public'
as $$
  select case
    when p_key is null or p_key in ('', 'all') then true
    when p_key in ('closed', 'cancelled') then p_status = p_key
    when p_key = 'realises' then p_status = 'closed' and p_closure = 'completed'
    when p_key = 'sans_suite' then p_status = 'closed' and p_closure = 'without_follow_up'
    when p_key in ('rdf', 'rdfs', 'visio') then p_type = p_key
    when p_key = 'ce_mois' then date_trunc('month', p_ref_date at time zone 'Europe/Paris')
                              = date_trunc('month', now() at time zone 'Europe/Paris')
    else false
  end
$$;

create or replace function public.archives_page(
  p_type    text default null,   -- Type Select (rdf / rdfs / visio)
  p_zone    text default null,   -- Zone Select (début du code postal)
  p_import  uuid default null,   -- Import Select
  p_search  text default null,   -- barre de recherche « tout champ »
  p_quick   text default 'all',  -- pastille de filtre rapide
  p_limit   integer default 50,
  p_offset  integer default 0
)
returns jsonb
language plpgsql
stable
security invoker
set search_path to 'public'
as $$
declare
  v_limit  int := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset int := greatest(coalesce(p_offset, 0), 0);
  v_ids    uuid[];
  v_month  date := date_trunc('month', now() at time zone 'Europe/Paris')::date;
  v_res    jsonb;
begin
  if not public.is_manager() then
    raise exception 'Réservé aux gestionnaires';
  end if;

  -- Recherche « tout champ » : on réutilise search_mandates (mêmes champs que les autres pages)
  if nullif(btrim(coalesce(p_search, '')), '') is not null then
    v_ids := public.search_mandates(btrim(p_search));
  end if;

  with base as (
    -- RLS : le gestionnaire ne voit que les mandats de son organisation
    select m.*
      from public.mandates m
     where m.workflow_stage = 'archived'
       and m.insurance_org_id = public.current_user_organization_id()
       and (nullif(p_type, '') is null or m.mandate_type::text = p_type)
       and (nullif(p_zone, '') is null or m.postal_code ilike p_zone || '%')
       and (p_import is null or m.import_id = p_import)
       and (v_ids is null or m.id = any (v_ids))
  ),
  flagged as (
    select b.*,
           (date_trunc('month', coalesce(b.closed_at, b.updated_at, b.created_at) at time zone 'Europe/Paris')::date = v_month) as this_month
      from base b
  ),
  filtered as (
    select f.*
      from flagged f
     where public.archives_quick_match(f.status::text, f.closure_type, f.mandate_type::text,
                                       coalesce(f.closed_at, f.updated_at, f.created_at), p_quick)
  ),
  page as (
    select f.*
      from filtered f
     order by f.closed_at desc nulls last, f.created_at desc
     limit v_limit offset v_offset
  )
  select jsonb_build_object(
    'total',  (select count(*) from filtered),
    'limit',  v_limit,
    'offset', v_offset,
    -- Compteurs des pastilles (avec les autres filtres appliqués)
    'counts', (select jsonb_build_object(
                 'all',        count(*),
                 'closed',     count(*) filter (where status::text = 'closed'),
                 'realises',   count(*) filter (where status::text = 'closed' and closure_type = 'completed'),
                 'sans_suite', count(*) filter (where status::text = 'closed' and closure_type = 'without_follow_up'),
                 'cancelled',  count(*) filter (where status::text = 'cancelled'),
                 'ce_mois',    count(*) filter (where this_month),
                 'rdf',        count(*) filter (where mandate_type::text = 'rdf'),
                 'rdfs',       count(*) filter (where mandate_type::text = 'rdfs'),
                 'visio',      count(*) filter (where mandate_type::text = 'visio'))
                 from flagged),
    'rows', coalesce((select jsonb_agg(jsonb_build_object(
                 'id', p.id, 'reference', p.reference, 'mandate_type', p.mandate_type,
                 'priority', p.priority, 'sinister_type', p.sinister_type,
                 'address_line_1', p.address_line_1, 'postal_code', p.postal_code, 'city', p.city,
                 'status', p.status, 'closure_type', p.closure_type,
                 'closed_at', p.closed_at, 'updated_at', p.updated_at, 'created_at', p.created_at,
                 'latitude', p.latitude, 'longitude', p.longitude,
                 'logo', coalesce(i.logo_url, nullif(p.requester_logo_url, '')),
                 'logo_name', coalesce(i.name, nullif(p.requester_company_name, ''), 'Particulier'))
               order by p.closed_at desc nulls last, p.created_at desc)
               from page p left join public.insurers i on i.id = p.insurer_id), '[]'::jsonb)
  ) into v_res;

  return v_res;
end
$$;

revoke all on function public.archives_quick_match(text, text, text, timestamptz, text) from public, anon;
revoke all on function public.archives_page(text, text, uuid, text, text, integer, integer) from public, anon;
grant execute on function public.archives_quick_match(text, text, text, timestamptz, text) to authenticated;
grant execute on function public.archives_page(text, text, uuid, text, text, integer, integer) to authenticated;


