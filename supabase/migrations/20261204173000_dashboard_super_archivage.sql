-- Tableau de bord : carte « Super archivage » du superviseur.
-- dashboard_bundle() renvoie en plus 'archiving' (super_archive_status()) pour le superviseur,
-- null pour les autres gestionnaires. Le reste de la réponse est inchangé.
create or replace function public.dashboard_bundle()
returns jsonb
language plpgsql
stable
set search_path to 'public'
as $$
declare
  v_sup  jsonb := '[]'::jsonb;
  v_arch jsonb := null;
begin
  begin
    v_sup := coalesce(public.supervision_dashboard(), '[]'::jsonb);
  exception when others then
    v_sup := '[]'::jsonb;
  end;
  begin
    if coalesce(public.is_supervisor(), false) then
      v_arch := public.super_archive_status();
    end if;
  exception when others then
    v_arch := null;
  end;
  return jsonb_build_object(
    'dashboard', public.manager_dashboard(),
    'supervision', v_sup,
    'is_supervisor', coalesce(public.is_supervisor(), false),
    'archiving', v_arch,
    'danger', case when jsonb_array_length(case when jsonb_typeof(v_sup) = 'array' then v_sup else '[]'::jsonb end) > 0
                   then public.danger_mandates_list() else '[]'::jsonb end);
end $$;
