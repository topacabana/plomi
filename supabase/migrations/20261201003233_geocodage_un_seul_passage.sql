-- O1 (audit d'optimisation du 01/12/2026) : géocodage en double.
-- Avant : chaque ligne insérée ou modifiée appelait geocode-addresses, et chaque appel retraitait
-- les mêmes adresses en attente (import de 25 mandats → ~200 enregistrements).
-- Après : 1) un seul appel par transaction (anti-rebond sur l'heure de la transaction) ;
--         2) un seul passage à la fois (bail de 2 min, repris par le passage suivant s'il expire).

create table if not exists public.geocode_run_state (
  id boolean primary key default true check (id),
  last_kick_at timestamptz,
  run_id uuid,
  lease_until timestamptz
);
insert into public.geocode_run_state (id) values (true) on conflict do nothing;
alter table public.geocode_run_state enable row level security;
revoke all on public.geocode_run_state from public, anon, authenticated;

-- Appel de la fonction : une fois par transaction au plus.
create or replace function public.geocode_kick_once()
returns void language plpgsql security definer set search_path = public as $$
declare v_kicked int;
begin
  update geocode_run_state set last_kick_at = now()
   where id and last_kick_at is distinct from now();
  get diagnostics v_kicked = row_count;
  if v_kicked > 0 then
    perform net.http_post(
      url := 'https://ybbzfedbdjgcahqajltm.supabase.co/functions/v1/geocode-addresses',
      headers := '{"Content-Type":"application/json"}'::jsonb,
      body := jsonb_build_object('token', (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token')),
      timeout_milliseconds := 30000);
  end if;
end $$;
revoke execute on function public.geocode_kick_once() from public, anon, authenticated;

create or replace function public.trg_geocode_kick()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.latitude is null and nullif(trim(coalesce(new.address_line_1,'') || coalesce(new.city,'')),'') is not null then
    perform public.geocode_kick_once();
  end if;
  return null;
end $$;

create or replace function public.trg_geocode_kick_insurer()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  if (new.latitude is null and nullif(trim(concat(new.address_line_1, new.city, new.postal_code)), '') is not null)
     or (new.catchment_latitude is null and nullif(trim(new.catchment_city), '') is not null) then
    perform public.geocode_kick_once();
  end if;
  return null;
end $$;

-- Liste des adresses à traiter : réservée au passage qui détient le bail.
create or replace function public.geocode_pending(p_token text, p_limit integer default 25, p_run uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_ok int;
begin
  if p_token is distinct from (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token') then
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
end $$;

create or replace function public.geocode_release(p_token text, p_run uuid)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if p_token is distinct from (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token') then
    raise exception 'Jeton invalide';
  end if;
  update geocode_run_state set run_id = null, lease_until = null where id and run_id = p_run;
end $$;

drop function if exists public.geocode_pending(text, integer);
revoke execute on function public.geocode_pending(text, integer, uuid) from public, anon, authenticated;
revoke execute on function public.geocode_release(text, uuid) from public, anon, authenticated;
grant execute on function public.geocode_pending(text, integer, uuid) to service_role;
grant execute on function public.geocode_release(text, uuid) to service_role;
