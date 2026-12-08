-- Journal d'activité : anonymisation à 12 mois au lieu de la suppression, suppression définitive à 5 ans.
-- Les statistiques (expert_quality_stats, kpi_report, profil expert, historique des mandats) lisent
-- activity_logs : supprimer à 12 mois faisait perdre abandons, suspensions et compteurs sur les périodes anciennes.
-- On garde la structure utile aux statistiques et on efface le texte libre, l'IP et le navigateur.

-- Motif : seul le libellé posé par le système est gardé (« Abandon expert », « Réattribution »…),
-- le texte saisi est effacé. Un motif sans libellé connu devient « Motif anonymisé ».
create or replace function public.anonymize_log_motif(p_motif text)
returns text language sql immutable set search_path = public
as $$
  select case
    when p_motif is null or btrim(p_motif) = '' then p_motif
    else coalesce((
      select l from unnest(array[
        'Abandon expert', 'Refus expert', 'Redrop', 'Réattribution', 'Retrait en liste de drop',
        'Remis en attente de diffusion', 'Attribution retirée depuis la fiche expert', 'Expert suspendu',
        'Non retenu', 'Refusé', 'Modifié', 'Interruption',
        'Export de ses données par l''expert (art. 15 et 20)']) l
       where p_motif = l or p_motif like l || ' :%' or p_motif like l || ':%'
       order by length(l) desc limit 1), 'Motif anonymisé')
  end
$$;

-- Clés conservées dans old_values_json / new_values_json : uniquement des données structurées
-- (statuts, identifiants techniques, compteurs, dates). Tout le reste (commentaires, recherches,
-- noms, texte libre) est retiré.
create or replace function public.anonymize_log_json(p jsonb)
returns jsonb language sql immutable set search_path = public
as $$
  select case when p is null or jsonb_typeof(p) <> 'object' then p else
    coalesce((select jsonb_object_agg(k, v) from jsonb_each(p) e(k, v)
               where k = any (array['status','expert_id','by','closure_type','assignment_type','list_ids','list_id',
                                    'kpi','seconds','count','mode','before','files_queued','kept','deleted','queued',
                                    'skipped','no_email','all','type','start','end','fields','mandates','source'])),
             '{}'::jsonb)
    || case when p ? 'motif' then jsonb_build_object('motif', public.anonymize_log_motif(p->>'motif')) else '{}'::jsonb end
    || jsonb_build_object('anonymized', true)
  end
$$;

create or replace function public.retention_sweep(p_dry_run boolean default true)
returns jsonb language plpgsql security definer set search_path = public, extensions
as $function$
declare
  v_codes int; v_orphans int; v_logs_anon int; v_logs_purged int; v_anon int;
  c_old constant timestamptz := now() - interval '5 years';
begin
  select count(*) into v_codes from mandates
   where status::text in ('closed', 'cancelled') and entry_code is not null;
  select count(*) into v_orphans from beneficiaries b
   where b.created_at < now() - interval '30 days'
     and not exists (select 1 from mandates m where m.beneficiary_id = b.id);
  select count(*) into v_logs_anon from activity_logs
   where created_at < now() - interval '12 months' and created_at >= c_old
     and not coalesce((new_values_json->>'anonymized')::boolean, false);
  select count(*) into v_logs_purged from activity_logs where created_at < c_old;
  select count(*) into v_anon from mandates
   where status::text in ('closed', 'cancelled') and coalesce(closed_at, updated_at) < c_old
     and address_line_1 <> 'Adresse anonymisée';

  if not p_dry_run then
    update mandates set entry_code = null
     where status::text in ('closed', 'cancelled') and entry_code is not null;

    delete from beneficiaries b
     where b.created_at < now() - interval '30 days'
       and not exists (select 1 from mandates m where m.beneficiary_id = b.id);

    -- Journal : anonymisé à 12 mois (les statistiques restent justes), supprimé à 5 ans
    update activity_logs set
        old_values_json = public.anonymize_log_json(old_values_json),
        new_values_json = public.anonymize_log_json(coalesce(new_values_json, '{}'::jsonb)),
        ip_address = null, user_agent = null
     where created_at < now() - interval '12 months' and created_at >= c_old
       and not coalesce((new_values_json->>'anonymized')::boolean, false);
    delete from activity_logs where created_at < c_old;

    with old as (
      update mandates set
        address_line_1 = 'Adresse anonymisée', address_line_2 = null, floor = null, entry_code = null,
        secondary_contact_first_name = null, secondary_contact_last_name = null,
        secondary_contact_mobile = null, secondary_contact_phone = null, secondary_contact_role = null,
        internal_notes = null, comments = null, description = null, symptoms = null,
        latitude = round(latitude, 2), longitude = round(longitude, 2)
       where status::text in ('closed', 'cancelled') and coalesce(closed_at, updated_at) < c_old
         and address_line_1 <> 'Adresse anonymisée'
      returning beneficiary_id)
    update beneficiaries b set first_name = 'Anonymisé', last_name = 'Anonymisé',
           mobile_phone = null, landline_phone = null, email = null
     where b.id in (select beneficiary_id from old)
       and not exists (select 1 from mandates m where m.beneficiary_id = b.id
                        and not (m.status::text in ('closed', 'cancelled') and coalesce(m.closed_at, m.updated_at) < c_old));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'at', now(),
    'entry_codes_cleared', v_codes, 'orphan_beneficiaries_deleted', v_orphans,
    'logs_anonymized', v_logs_anon, 'logs_purged', v_logs_purged, 'mandates_anonymized', v_anon);
end
$function$;

revoke all on function public.retention_sweep(boolean) from public, anon, authenticated;
grant execute on function public.retention_sweep(boolean) to service_role;
revoke all on function public.anonymize_log_motif(text) from public, anon, authenticated;
revoke all on function public.anonymize_log_json(jsonb) from public, anon, authenticated;
