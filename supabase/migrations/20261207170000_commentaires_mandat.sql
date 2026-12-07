-- Commentaires libres des gestionnaires sur un mandat (décision Thomas, 07/12/2026)
--  * enregistrés dans le journal (activity_logs, action « mandate_comment ») : date, auteur, statut du moment, texte ;
--    ils apparaissent dans l'historique du mandat (fenêtre + export PDF) ;
--  * ni modifiables ni supprimables (trace) : pour corriger, on ajoute un commentaire ;
--  * les autres gestionnaires de l'organisation reçoivent une notification « 💬 » (l'auteur non) ;
--    l'icône 💬 des listes / de la fiche affiche un point rouge tant qu'une notification « 💬 » du mandat est non lue ;
--  * ouvrir la fenêtre de commentaires marque ces notifications comme lues.

-- 1. Libellés d'historique ------------------------------------------------------------------
do $do$
declare v text;
begin
  v := pg_get_viewdef('public.mandate_history'::regclass, true);
  v := replace(v,
    $x$WHEN ev.action = 'report_validated'::text THEN 'Rapport validé'::text$x$,
    $x$WHEN ev.action = 'report_validated'::text THEN 'Rapport validé'::text
            WHEN ev.action = 'mandate_comment'::text THEN 'Commentaire'::text
            WHEN ev.action = 'redrop_created'::text THEN 'Rapport refusé : redrop créé'::text$x$);
  if position('mandate_comment' in v) = 0 then raise exception 'Vue mandate_history : libellé non inséré'; end if;
  execute 'create or replace view public.mandate_history as ' || v;
end $do$;

do $do$
declare d text;
begin
  d := replace(pg_get_functiondef('public.activity_label(text, jsonb, jsonb)'::regprocedure),
    $x$    when 'redrop_created' then 'Rapport refusé : redrop créé'$x$,
    $x$    when 'redrop_created' then 'Rapport refusé : redrop créé'
    when 'mandate_comment' then 'Commentaire'$x$);
  execute d;
end $do$;

-- 2. Lecture des commentaires (marque les notifications « 💬 » du mandat comme lues) ---------
create or replace function public.manager_mandate_comments(p_mandate_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_org uuid := public.current_user_organization_id(); v_m public.mandates%rowtype; v_list jsonb;
begin
  if not public.is_manager() then return jsonb_build_object('ok', false, 'error', 'Réservé aux gestionnaires.'); end if;
  select * into v_m from public.mandates where id = p_mandate_id and insurance_org_id = v_org;
  if not found then return jsonb_build_object('ok', false, 'error', 'Mandat introuvable dans votre organisation.'); end if;

  update public.notifications set is_read = true, read_at = now()
   where user_id = auth.uid() and mandate_id = p_mandate_id and not is_read and title like '💬%';

  select coalesce(jsonb_agg(jsonb_build_object(
           'at', l.created_at,
           'author', coalesce(nullif(btrim(concat_ws(' ', up.first_name, up.last_name)), ''), 'Gestionnaire'),
           'mine', l.user_id = auth.uid(),
           'status_label', public.mandate_status_label(l.new_values_json->>'status'),
           'comment', l.new_values_json->>'comment') order by l.created_at desc), '[]'::jsonb)
    into v_list
    from public.activity_logs l
    left join public.user_profiles up on up.id = l.user_id
   where l.entity_type = 'mandate' and l.entity_id = p_mandate_id and l.action = 'mandate_comment';

  return jsonb_build_object('ok', true, 'mandate_id', v_m.id, 'reference', v_m.reference,
                            'status_label', public.mandate_status_label(v_m.status::text), 'comments', v_list);
end $$;
revoke all on function public.manager_mandate_comments(uuid) from public, anon;
grant execute on function public.manager_mandate_comments(uuid) to authenticated;

-- 3. Ajout d'un commentaire ------------------------------------------------------------------
create or replace function public.manager_mandate_comment_add(p_mandate_id uuid, p_comment text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_org uuid := public.current_user_organization_id();
  v_m public.mandates%rowtype;
  v_c text := nullif(btrim(coalesce(p_comment, '')), '');
  v_name text;
begin
  if not public.is_manager() then return jsonb_build_object('ok', false, 'error', 'Réservé aux gestionnaires.'); end if;
  select * into v_m from public.mandates where id = p_mandate_id and insurance_org_id = v_org;
  if not found then return jsonb_build_object('ok', false, 'error', 'Mandat introuvable dans votre organisation.'); end if;
  if v_c is null then return jsonb_build_object('ok', false, 'error', 'Écrivez votre commentaire.'); end if;
  if length(v_c) > 2000 then return jsonb_build_object('ok', false, 'error', 'Commentaire trop long (2 000 caractères maximum).'); end if;

  insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), v_org, 'mandate', v_m.id, 'mandate_comment',
          jsonb_build_object('comment', v_c, 'status', v_m.status::text));

  select coalesce(nullif(btrim(concat_ws(' ', first_name, last_name)), ''), 'un gestionnaire') into v_name
    from public.user_profiles where id = auth.uid();
  perform public.notify_managers(v_org, 'message',
    '💬 ' || coalesce(v_m.reference, '') || ' : commentaire de ' || coalesce(v_name, 'un gestionnaire'),
    left(v_c, 200) || case when length(v_c) > 200 then '…' else '' end,
    v_m.id, 'mandate', v_m.id, 'mandate_details', auth.uid());

  return public.manager_mandate_comments(p_mandate_id);
end $$;
revoke all on function public.manager_mandate_comment_add(uuid, text) from public, anon;
grant execute on function public.manager_mandate_comment_add(uuid, text) to authenticated;
