-- 10/12/2026 — L'ouverture de la page de lancement vaut engagement et peut se faire avant le déplacement :
-- elle ne doit plus enregistrer l'heure d'arrivée (indicateur « respect des créneaux »).
-- L'arrivée est posée par la vérification de présence (code, décharge, validation gestionnaire),
-- ou à défaut au démarrage de l'expertise (« Commencer l'expertise »).
do $patch$
declare d text; n text;
begin
  d := pg_get_functiondef('public.expert_launch_data'::regproc);
  -- (bloc « heure d'arrivée » retiré ; le bloc d'engagement qui le suit est conservé)
  n := replace(d, substring(d from '(  if v_m\.arrived_at is null and v_m\.status in \(''assigned'', ''in_progress''\) then[^;]*;[^;]*;\s*end if;\n)'), '');
  if n is null or n = d then raise exception 'Patch expert_launch_data : bloc arrivée introuvable'; end if;
  execute n;

  d := pg_get_functiondef('public.expert_start_mandate'::regproc);
  n := replace(d, $o$    perform public.transition_mandate_status(p_mandate_id, 'in_progress');$o$,
$n$    perform public.transition_mandate_status(p_mandate_id, 'in_progress');
    if v_m.arrived_at is null then
        update public.mandates set arrived_at = now() where id = p_mandate_id;
        insert into public.expert_performance_logs (expert_id, event_type, mandate_id, metadata)
        values (v_expert, 'arrived_on_site', p_mandate_id,
                jsonb_build_object('planned_at', coalesce(v_m.selected_slot_at, v_m.slot_1_at)));
    end if;$n$);
  if n = d then raise exception 'Patch expert_start_mandate introuvable'; end if;
  execute n;
end
$patch$;
