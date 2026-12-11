-- Les photos et vidéos des rapports sont dans report_media. Quatre fonctions lisaient
-- encore l'ancien tableau rdf_report_rooms.photos, qui n'est plus alimenté (toujours vide) :
--   report_is_complete       : aucun rapport RDF n'était « complet » ;
--   kpi_report               : « photos par rapport » toujours à 0 ;
--   plo_expert_scores        : le critère précision ne mesurait que les commentaires ;
--   expert_list_rule_members : même critère pour la liste automatique « top précision ».
-- Correction : on compte dans report_media. Règle de complétude retenue (11/12/2026) :
-- chaque pièce investiguée a au moins un média, toutes étapes confondues.
-- Remplacement de texte exact : la migration échoue si le texte attendu est introuvable.
do $mig$
declare
  r record; v_def text; v_new text;
begin
  for r in select * from (values
    ('public.report_is_complete(uuid)',
     'or coalesce(cardinality(rr.photos),0) = 0',
     'or not exists (select 1 from public.report_media rm where rm.mandate_id = r.mandate_id
                                and lower(trim(coalesce(rm.room,''''))) = lower(trim(coalesce(rr.room,''''))))'),
    ('public.kpi_report(date,date,text,uuid[],text[])',
     'coalesce((select sum(cardinality(rr.photos)) from public.rdf_report_rooms rr where rr.report_id = r.id), 0) photos',
     '(select count(*) from public.report_media rm where rm.mandate_id = r.mandate_id and rm.media_type = ''photo'') photos'),
    ('public.plo_expert_scores()',
     'avg(coalesce(ph.n,0) + coalesce(cardinality(r.inspection_photos),0))',
     'avg((select count(*) from public.report_media rm where rm.mandate_id = r.mandate_id) + coalesce(cardinality(r.inspection_photos),0))'),
    ('public.expert_list_rule_members(text)',
     'avg(coalesce(ph.n,0) + coalesce(cardinality(r.inspection_photos),0))',
     'avg((select count(*) from public.report_media rm where rm.mandate_id = r.mandate_id) + coalesce(cardinality(r.inspection_photos),0))')
  ) t(fn, old_txt, new_txt) loop
    v_def := pg_get_functiondef(r.fn::regprocedure);
    if position(r.old_txt in v_def) = 0 then
      raise exception 'Texte attendu introuvable dans %', r.fn;
    end if;
    v_new := replace(v_def, r.old_txt, r.new_txt);
    execute v_new;
  end loop;
end $mig$;
