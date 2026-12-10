-- Écoconception du tableau de bord (11/12/2026) :
-- les indicateurs sur 30 jours, l'activité sur 14 jours et la couverture des experts
-- ne servent qu'au superviseur. Pour un gestionnaire simple, ces données ne sont
-- plus calculées pour la couverture et plus envoyées au navigateur pour les indicateurs.

create or replace function public.coverage_bundle()
 returns jsonb
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare v_cov jsonb; v_growth jsonb;
begin
  -- Gestionnaire simple : rien à calculer ni à transférer
  if not coalesce(public.is_supervisor(), false) then
    return jsonb_build_object('coverage', null, 'growth', null);
  end if;
  begin v_cov := public.coverage_dashboard(); exception when others then v_cov := null; end;
  begin v_growth := public.coverage_growth(); exception when others then v_growth := null; end;
  return jsonb_build_object('coverage', v_cov, 'growth', v_growth);
end $function$;

create or replace function public.dashboard_bundle()
 returns jsonb
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare
  v_sup  jsonb := '[]'::jsonb;
  v_arch jsonb := null;
  v_is_sup boolean := coalesce(public.is_supervisor(), false);
  v_dash jsonb;
begin
  begin
    v_sup := coalesce(public.supervision_dashboard(), '[]'::jsonb);
  exception when others then
    v_sup := '[]'::jsonb;
  end;
  begin
    if v_is_sup then
      v_arch := public.super_archive_status();
    end if;
  exception when others then
    v_arch := null;
  end;
  v_dash := public.manager_dashboard();
  -- Gestionnaire simple : on n'envoie pas les indicateurs 30 jours ni la tendance 14 jours
  if not v_is_sup then
    v_dash := v_dash - 'kpi' - 'trend';
  end if;
  return jsonb_build_object(
    'dashboard', v_dash,
    'supervision', v_sup,
    'is_supervisor', v_is_sup,
    'archiving', v_arch,
    'danger', case when jsonb_array_length(case when jsonb_typeof(v_sup) = 'array' then v_sup else '[]'::jsonb end) > 0
                   then public.danger_mandates_list() else '[]'::jsonb end);
end $function$;
