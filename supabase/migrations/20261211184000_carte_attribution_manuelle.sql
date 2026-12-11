-- Attribution manuelle (11/12/2026) : carte de contrôle dans le récapitulatif.
-- manual_assignment_data renvoie aussi les coordonnées des mandats et des experts,
-- pour afficher sur une carte les choix cochés (un écart géographique anormal se voit).
do $mig$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.manual_assignment_data(uuid[])'::regprocedure);
  if position('''postal_code'', m.postal_code,' in v_def) = 0
     or position('''postal_code'', e.postal_code,' in v_def) = 0 then
    raise exception 'Corps inattendu dans manual_assignment_data';
  end if;
  if position('''latitude'', m.latitude' in v_def) > 0 then
    return;  -- déjà fait
  end if;
  v_new := replace(v_def, '''postal_code'', m.postal_code,',
                   '''postal_code'', m.postal_code, ''latitude'', m.latitude, ''longitude'', m.longitude,');
  v_new := replace(v_new, '''postal_code'', e.postal_code,',
                   '''postal_code'', e.postal_code, ''latitude'', e.latitude, ''longitude'', e.longitude,');
  execute v_new;
end $mig$;
