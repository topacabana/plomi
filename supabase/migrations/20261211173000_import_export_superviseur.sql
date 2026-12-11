-- Import CSV et export Excel des mandats réservés au superviseur (11/12/2026) :
-- tâches sensibles (création de mandats en masse, extraction de données personnelles).
-- Les boutons sont déjà masqués au gestionnaire simple ; la base refuse aussi l'appel.
do $mig$
declare
  fn text; v_def text; v_guard constant text := E'\nbegin\n  if not coalesce(public.is_supervisor(), false) then\n    raise exception ''Réservé au superviseur'' using errcode = ''42501'';\n  end if;\n';
begin
  foreach fn in array array[
    'public.csv_import_analyze(text,text,text)',
    'public.csv_import_build(jsonb)',
    'public.csv_import_commit(jsonb)',
    'public.mandates_export(date,date,uuid[],uuid)'
  ] loop
    v_def := pg_get_functiondef(fn::regprocedure);
    if position(E'\nbegin\n' in v_def) = 0 then
      raise exception 'Corps inattendu dans %', fn;
    end if;
    if position('Réservé au superviseur' in v_def) > 0 then
      continue;
    end if;
    execute regexp_replace(v_def, E'\nbegin\n', v_guard);
  end loop;
end $mig$;
