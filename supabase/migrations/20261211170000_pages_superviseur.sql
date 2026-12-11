-- Pages réservées au superviseur (11/12/2026) : Assureurs, Teams d'experts, Recrutement.
-- Le menu et la navigation les masquent déjà au gestionnaire simple ; la base refuse
-- désormais aussi leurs fonctions de lecture si l'appelant n'est pas superviseur.
-- (Les écritures étaient déjà réservées : insurer_save, insurer_archive, insurer_delete,
-- save_expert_list, duplicate_expert_list, recruit_experts, kpi_page_data, kpi_report.)
-- On ajoute le contrôle en tête du corps : la migration échoue si le corps n'a pas la forme attendue.
do $mig$
declare
  fn text; v_def text; v_guard constant text := E'\nbegin\n  if not coalesce(public.is_supervisor(), false) then\n    raise exception ''Réservé au superviseur'' using errcode = ''42501'';\n  end if;\n';
begin
  foreach fn in array array[
    'public.insurer_detail(uuid)',
    'public.insurer_save_form(uuid,text,text,text,text,text,text,text,text,text,text,text)',
    'public.recruitment_data()',
    'public.recruitment_fiche(uuid)',
    'public.recruitment_expert_stats(uuid,date,date,text)',
    'public.expert_lists_page_data()'
  ] loop
    v_def := pg_get_functiondef(fn::regprocedure);
    if position(E'\nbegin\n' in v_def) = 0 then
      raise exception 'Corps inattendu dans %', fn;
    end if;
    if position('Réservé au superviseur' in v_def) > 0 then
      continue;  -- déjà protégé
    end if;
    execute regexp_replace(v_def, E'\nbegin\n', v_guard);  -- première occurrence seulement
  end loop;
end $mig$;
