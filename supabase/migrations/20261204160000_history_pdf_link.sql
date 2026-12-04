-- Onglet « Historique » de la page Archives : ouverture du PDF figé d'un mandat super-archivé.
-- Le gestionnaire (de l'organisation du dossier) reçoit un lien court valable 10 minutes
-- (Edge Function l -> lien signé du stockage privé). Chaque ouverture est tracée (RGPD).
create or replace function public.history_pdf_link(p_id uuid)
returns text
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare
  r      mandate_records;
  v_code text;
  v_abc  constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  v_raw  bytea := gen_random_bytes(10);
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  select * into r from mandate_records
   where id = p_id and organization_id = public.current_user_organization_id();
  if not found then raise exception 'Dossier introuvable dans l''historique'; end if;

  select string_agg(substr(v_abc, 1 + get_byte(v_raw, i) % length(v_abc), 1), '' order by i)
    into v_code from generate_series(0, 9) i;

  insert into short_links (code, bucket, path, file_name, created_by, expires_at)
  values (v_code, 'documents', r.pdf_path, 'dossier_' || r.reference || '.pdf', auth.uid(), now() + interval '10 minutes');

  insert into activity_logs (user_id, organization_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), r.organization_id, 'mandate', r.id, 'history_pdf_opened',
          jsonb_build_object('reference', r.reference));

  return 'https://ybbzfedbdjgcahqajltm.supabase.co/functions/v1/l?c=' || v_code;
end $$;
revoke all on function public.history_pdf_link(uuid) from public, anon;
grant execute on function public.history_pdf_link(uuid) to authenticated;
