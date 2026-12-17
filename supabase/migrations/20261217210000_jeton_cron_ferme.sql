-- Jeton des tâches planifiées : fermer en cas d'absence du secret (17/12/2026).
-- Révélé par le test pgTAP 40 : si le secret 'travel_cron_token' manque dans le Vault,
--   · cron_token_ok renvoyait NULL : « if not cron_token_ok(...) » ne levait pas d'erreur (tout jeton passait) ;
--   · les fonctions qui comparaient elles-mêmes (« p_token is distinct from (secret) ») acceptaient un jeton vide.
-- Correction : cron_token_ok renvoie toujours vrai ou faux, et toutes les fonctions passent par lui.
-- travel_pending (qui renvoie la clé Google) et travel_save ne sont plus appelables par un compte connecté :
-- seule l'Edge Function travel-times les appelle, avec la clé service.
-- En production, le secret existe : le comportement des tâches planifiées ne change pas.

create or replace function public.cron_token_ok(p_token text)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select coalesce(
    nullif(p_token, '') is not null
    and p_token = (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token'),
    false)
$function$;

CREATE OR REPLACE FUNCTION public.geocode_pending(p_token text, p_limit integer DEFAULT 25, p_run uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare v_ok int;
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  if p_run is not null then
    update geocode_run_state set run_id = p_run, lease_until = now() + interval '2 minutes'
     where id and (run_id = p_run or lease_until is null or lease_until < now());
    get diagnostics v_ok = row_count;
    if v_ok = 0 then
      return jsonb_build_object('items', '[]'::jsonb, 'busy', true);
    end if;
  end if;
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(x) from (
      (select 'mandate' as kind, m.id, concat_ws(' ', nullif(trim(m.address_line_1), ''), m.postal_code, m.city) as q, null::text as type
         from mandates m
        where m.latitude is null and nullif(trim(concat(m.address_line_1, m.city, m.postal_code)), '') is not null
          and (m.geocode_error is null or m.geocoded_at < now() - interval '1 day')
        order by m.created_at desc limit p_limit)
      union all
      (select 'expert', e.id, concat_ws(' ', nullif(trim(e.address_line_1), ''), e.postal_code, e.city), null
         from experts e
        where e.latitude is null and nullif(trim(concat(e.address_line_1, e.city, e.postal_code)), '') is not null
          and (e.geocode_error is null or e.geocoded_at < now() - interval '1 day')
        limit p_limit)
      union all
      (select 'insurer', i.id, concat_ws(' ', nullif(trim(i.address_line_1), ''), i.postal_code, i.city), null
         from insurers i
        where i.archived_at is null and i.latitude is null and nullif(trim(concat(i.address_line_1, i.city, i.postal_code)), '') is not null
          and (i.geocode_error is null or i.geocoded_at < now() - interval '1 day')
        limit p_limit)
      union all
      (select 'insurer_zone', i.id, concat_ws(' ', i.catchment_city, i.catchment_postal_code), 'municipality'
         from insurers i
        where i.archived_at is null and i.catchment_latitude is null and nullif(trim(i.catchment_city), '') is not null
          and (i.catchment_geocode_error is null or i.catchment_geocoded_at < now() - interval '1 day')
        limit p_limit)
    ) x), '[]'::jsonb), 'busy', false);
end $function$;

CREATE OR REPLACE FUNCTION public.geocode_release(p_token text, p_run uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  update geocode_run_state set run_id = null, lease_until = null where id and run_id = p_run;
end $function$;

CREATE OR REPLACE FUNCTION public.geocode_save_place(p_token text, p_kind text, p_id uuid, p_lat numeric, p_lng numeric, p_postcode text DEFAULT NULL::text, p_error text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  if p_kind = 'mandate' then
    update mandates set latitude = p_lat, longitude = p_lng, geocoded_at = now(), geocode_error = p_error where id = p_id;
  elsif p_kind = 'expert' then
    update experts set latitude = p_lat, longitude = p_lng, geocoded_at = now(), geocode_error = p_error where id = p_id;
  elsif p_kind = 'insurer' then
    update insurers set latitude = p_lat, longitude = p_lng, geocoded_at = now(), geocode_error = p_error where id = p_id;
  elsif p_kind = 'insurer_zone' then
    update insurers set catchment_latitude = p_lat, catchment_longitude = p_lng,
           catchment_postal_code = coalesce(catchment_postal_code, p_postcode),
           catchment_geocoded_at = now(), catchment_geocode_error = p_error where id = p_id;
  else
    raise exception 'Type inconnu';
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.storage_purge_done(p_token text, p_id bigint, p_error text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  update storage_purge_queue set done_at = case when p_error is null then now() end, error = p_error where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.storage_purge_pending(p_token text, p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'bucket', bucket, 'path', path) order by id)
                     from (select * from storage_purge_queue where done_at is null and error is null order by id limit p_limit) q), '[]');
end $function$;

CREATE OR REPLACE FUNCTION public.travel_pending(p_token text, p_limit integer DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  return jsonb_build_object(
    'key', (select decrypted_secret from vault.decrypted_secrets where name = 'google_maps_key'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'from', x.latitude || ',' || x.longitude, 'to', m.latitude || ',' || m.longitude, 'expert_id', x.id))
      from (select m.* from public.mandates m
             where m.assigned_expert_id is not null and m.latitude is not null and m.longitude is not null
               and (m.travel_expert_id is distinct from m.assigned_expert_id)
             order by m.assigned_at desc nulls last limit p_limit) m
      join public.experts x on x.id = m.assigned_expert_id and x.latitude is not null and x.longitude is not null), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.travel_save(p_token text, p_mandate_id uuid, p_expert_id uuid, p_minutes integer, p_km numeric, p_error text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.cron_token_ok(p_token) then
    raise exception 'Jeton invalide';
  end if;
  update public.mandates set travel_time_min = p_minutes, travel_distance_km = p_km, travel_expert_id = p_expert_id,
         travel_computed_at = now(), travel_error = p_error
   where id = p_mandate_id;
end $function$;

revoke execute on function public.travel_pending(text,integer) from authenticated, anon, public;
revoke execute on function public.travel_save(text,uuid,uuid,integer,numeric,text) from authenticated, anon, public;
grant execute on function public.travel_pending(text,integer) to service_role;
grant execute on function public.travel_save(text,uuid,uuid,integer,numeric,text) to service_role;
