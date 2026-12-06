-- E-mails au bénéficiaire, envoyés par la fonction beneficiary-mail (Brevo) via une file d'attente.
--   welcome    : à la diffusion (passage en « dropped »), une seule fois par mandat
--   assigned   : à l'attribution d'un expert (nom, société, créneau retenu)
--   completion : lien « choisissez vos créneaux » envoyé en masse depuis un import
-- Respecte mandates.email_alert_enabled pour welcome / assigned. Rien n'est envoyé sans e-mail.
-- La file est traitée chaque minute par pg_cron (appel seulement s'il y a du travail).

create table if not exists public.beneficiary_email_outbox (
  id uuid primary key default gen_random_uuid(),
  mandate_id uuid not null references public.mandates(id) on delete cascade,
  kind text not null check (kind in ('welcome', 'assigned', 'completion')),
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed', 'skipped')),
  attempts integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
create unique index if not exists beneficiary_email_outbox_welcome_uq
  on public.beneficiary_email_outbox (mandate_id) where kind = 'welcome';
create index if not exists beneficiary_email_outbox_pending_idx
  on public.beneficiary_email_outbox (created_at) where status = 'pending';
alter table public.beneficiary_email_outbox enable row level security;
-- Aucune policy : accès uniquement par les fonctions security definer / clé service.

create or replace function public.trg_beneficiary_emails()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_has_mail boolean;
begin
  if not coalesce(new.email_alert_enabled, false) then return new; end if;
  select coalesce(nullif(btrim(b.email), ''), null) is not null into v_has_mail
    from public.beneficiaries b where b.id = new.beneficiary_id;
  if not coalesce(v_has_mail, false) then return new; end if;

  if new.status = 'dropped' and old.status is distinct from 'dropped' then
    insert into public.beneficiary_email_outbox (mandate_id, kind)
    values (new.id, 'welcome') on conflict do nothing;
  end if;

  if new.assigned_expert_id is not null and new.assigned_expert_id is distinct from old.assigned_expert_id then
    insert into public.beneficiary_email_outbox (mandate_id, kind, payload)
    values (new.id, 'assigned', jsonb_build_object('expert_id', new.assigned_expert_id));
  end if;
  return new;
end $$;

drop trigger if exists beneficiary_emails on public.mandates;
create trigger beneficiary_emails
  after update of status, assigned_expert_id on public.mandates
  for each row execute function public.trg_beneficiary_emails();

-- Lecture de la file par la fonction d'envoi (jeton cron obligatoire). Les données sont lues à l'envoi.
create or replace function public.beneficiary_outbox_pending(p_token text, p_limit integer default 50)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.cron_token_ok(p_token) then raise exception 'Jeton invalide'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', o.id, 'kind', o.kind, 'token', o.payload->>'token',
      'email', b.email, 'first_name', b.first_name, 'last_name', b.last_name,
      'reference', m.reference, 'insurer_file_number', m.insurer_file_number,
      'organization', org.name, 'insurer', coalesce(i.name, nullif(m.requester_company_name, '')),
      'address', concat_ws(', ', m.address_line_1, nullif(concat_ws(' ', m.postal_code, m.city), '')),
      'slot_at', m.selected_slot_at,
      'expert_first_name', e.first_name, 'expert_last_name', e.last_name, 'expert_company', e.company_name,
      'still_assigned', (o.kind <> 'assigned' or m.assigned_expert_id::text = o.payload->>'expert_id'))
      order by o.created_at)
      from (select * from public.beneficiary_email_outbox
             where status = 'pending' and attempts < 3
             order by created_at
             limit least(greatest(coalesce(p_limit, 50), 1), 200)) o
      join public.mandates m on m.id = o.mandate_id
      left join public.beneficiaries b on b.id = m.beneficiary_id
      left join public.organizations org on org.id = m.insurance_org_id
      left join public.insurers i on i.id = m.insurer_id
      left join public.experts e on e.id = (o.payload->>'expert_id')::uuid), '[]'::jsonb);
end $$;

create or replace function public.beneficiary_outbox_done(p_token text, p_id uuid, p_status text, p_error text default null)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.cron_token_ok(p_token) then raise exception 'Jeton invalide'; end if;
  update public.beneficiary_email_outbox
     set attempts = attempts + 1,
         status = case when p_status in ('sent', 'skipped') then p_status
                       when attempts + 1 >= 3 then 'failed' else 'pending' end,
         last_error = left(p_error, 500),
         sent_at = case when p_status = 'sent' then now() else sent_at end,
         payload = case when p_status in ('sent', 'skipped') or attempts + 1 >= 3 then payload - 'token' else payload end
   where id = p_id;
  -- Lien de complétion jamais parti : le mandat redevient « incomplet »
  update public.mandates m set completion_status = 'incomplete', completion_requested_at = null
    from public.beneficiary_email_outbox o
   where o.id = p_id and o.kind = 'completion' and o.status = 'failed' and m.id = o.mandate_id
     and m.completion_status = 'awaiting_client';
end $$;

-- Envoi groupé « choisissez vos créneaux » pour un import (gestionnaire).
create or replace function public.manager_completion_bulk(p_import_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; v_token text; v_queued int := 0; v_no_mail int := 0; v_skipped int := 0;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  if not exists (select 1 from public.mandate_imports where id = p_import_id and organization_id = public.current_user_organization_id()) then
    raise exception 'Import introuvable';
  end if;
  for r in
    select m.id, m.completion_status, m.status::text st, b.email
      from public.mandates m left join public.beneficiaries b on b.id = m.beneficiary_id
     where m.import_id = p_import_id and m.insurance_org_id = public.current_user_organization_id()
     for update of m
  loop
    if r.completion_status = 'complete' or r.st not in ('draft', 'new', 'drop_pending')
       or exists (select 1 from public.mandate_completion_tokens t where t.mandate_id = r.id and t.used_at is null and t.expires_at > now())
       or exists (select 1 from public.beneficiary_email_outbox o where o.mandate_id = r.id and o.kind = 'completion' and o.status = 'pending') then
      v_skipped := v_skipped + 1; continue;
    end if;
    if r.email is null or btrim(r.email) = '' then v_no_mail := v_no_mail + 1; continue; end if;
    v_token := translate(encode(gen_random_bytes(24), 'base64'), '+/=', '-_');
    insert into public.mandate_completion_tokens (mandate_id, token_hash, sent_to, created_by)
    values (r.id, encode(digest(v_token, 'sha256'), 'hex'), r.email, auth.uid());
    update public.mandates set completion_status = 'awaiting_client', completion_requested_at = now() where id = r.id;
    insert into public.beneficiary_email_outbox (mandate_id, kind, payload) values (r.id, 'completion', jsonb_build_object('token', v_token));
    v_queued := v_queued + 1;
  end loop;
  insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action, new_values_json)
  values (auth.uid(), public.current_user_organization_id(), 'mandate_import', p_import_id, 'completion_bulk_sent',
          jsonb_build_object('queued', v_queued, 'no_email', v_no_mail, 'skipped', v_skipped));
  return jsonb_build_object('queued', v_queued, 'no_email', v_no_mail, 'skipped', v_skipped);
end $$;

revoke all on function public.beneficiary_outbox_pending(text, integer) from public, anon, authenticated;
revoke all on function public.beneficiary_outbox_done(text, uuid, text, text) from public, anon, authenticated;
revoke all on function public.manager_completion_bulk(uuid) from public, anon;
grant execute on function public.manager_completion_bulk(uuid) to authenticated;

-- Purge : lignes traitées gardées 3 mois
select cron.unschedule('purge_beneficiary_mail') where exists (select 1 from cron.job where jobname = 'purge_beneficiary_mail');
select cron.schedule('purge_beneficiary_mail', '19 3 * * *', $c$
  delete from public.beneficiary_email_outbox where status <> 'pending' and created_at < now() - interval '3 months'
$c$);
