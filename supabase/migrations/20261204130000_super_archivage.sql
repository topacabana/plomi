-- Super archivage PLOMI (décisions du 04/12/2026, voir claude/super-archivage-plomi.md)
--
-- 1. Dès qu'un mandat passe en Archives (clôturé ou annulé), une Edge Function (freeze-mandate-pdf,
--    appelée par pg_cron) fabrique son PDF figé : rapport + photos + preuves + journal complet.
--    Fichiers : documents/archives/<organisation>/<mandat>/dossier.pdf (+ videos/ : vidéos conservées).
-- 2. Chaque mois, super_archive_run() déplace les archives clôturées depuis plus de 12 mois
--    vers mandate_records (historique allégé), met en file la suppression des photos et supprime
--    le mandat (les tables techniques suivent par ON DELETE CASCADE).
-- 3. Au bout de 5 ans, l'historique (ligne + PDF + vidéos) est purgé définitivement.
-- 4. Le superviseur voit le compte rendu sur son tableau de bord (super_archive_status).

-- ---------------------------------------------------------------------------------------------
-- PDF figé sur le mandat
alter table public.mandates
  add column if not exists frozen_pdf_path     text,
  add column if not exists frozen_pdf_at       timestamptz,
  add column if not exists frozen_pdf_attempts integer not null default 0,
  add column if not exists frozen_pdf_error    text;

-- ---------------------------------------------------------------------------------------------
-- Historique allégé (un mandat super-archivé = une ligne)
create table if not exists public.mandate_records (
  id                     uuid primary key,          -- même id que l'ancien mandat
  organization_id        uuid not null references public.organizations(id) on delete cascade,
  reference              text not null,
  insurer_file_number    text,
  insurer_id             uuid,
  insurer_name           text,
  mandate_type           text,
  status                 text,                      -- closed / cancelled
  closure_type           text,
  sinister_type          text,
  created_at             timestamptz,
  started_at             timestamptz,
  closed_at              timestamptz,
  expert_id              uuid,
  expert_name            text,
  -- Bénéficiaire : minimisation RGPD (de quoi retrouver le dossier, pas de quoi le contacter)
  beneficiary_last_name  text,
  beneficiary_first_name text,
  postal_code            text,
  city                   text,
  -- Preuves juridiques conservées en base
  presence               jsonb,                     -- méthode, date, validé par, motif
  consents               jsonb not null default '[]'::jsonb,  -- décharges pour investigations destructives
  -- Fichiers conservés
  pdf_path               text not null,             -- documents/archives/<org>/<mandat>/dossier.pdf
  video_paths            text[] not null default '{}',
  super_archived_at      timestamptz not null default now(),
  purge_after            timestamptz not null       -- fin de la conservation (5 ans après clôture)
);

create index if not exists mandate_records_org_idx    on public.mandate_records (organization_id, closed_at desc);
create index if not exists mandate_records_ref_idx    on public.mandate_records (reference);
create index if not exists mandate_records_name_idx   on public.mandate_records (organization_id, lower(beneficiary_last_name));
create index if not exists mandate_records_purge_idx  on public.mandate_records (purge_after);

alter table public.mandate_records enable row level security;

-- Lecture : gestionnaires de l'organisation. Aucune écriture depuis l'application.
drop policy if exists "gestionnaire : historique de son organisation" on public.mandate_records;
create policy "gestionnaire : historique de son organisation" on public.mandate_records
  for select to authenticated
  using (public.is_manager() and organization_id = public.current_user_organization_id());

-- ---------------------------------------------------------------------------------------------
-- Comptes rendus des passages mensuels (tableau de bord du superviseur)
create table if not exists public.super_archive_runs (
  id            bigint generated always as identity primary key,
  ran_at        timestamptz not null default now(),
  dry_run       boolean not null default false,
  moved         integer not null default 0,   -- mandats passés en historique
  waiting_pdf   integer not null default 0,   -- éligibles mais PDF figé absent (bloqués)
  purged        integer not null default 0,   -- lignes d'historique de plus de 5 ans purgées
  by_org        jsonb not null default '{}'::jsonb
);
alter table public.super_archive_runs enable row level security;
-- Pas de policy : lecture uniquement via super_archive_status() (superviseur)

-- ---------------------------------------------------------------------------------------------
-- Stockage : le gestionnaire peut lire les fichiers d'historique de son organisation
drop policy if exists "documents : historique de son organisation" on storage.objects;
create policy "documents : historique de son organisation" on storage.objects
  for select to authenticated
  using (bucket_id = 'documents'
         and (storage.foldername(name))[1] = 'archives'
         and (storage.foldername(name))[2] = public.current_user_organization_id()::text
         and public.is_manager());

-- ---------------------------------------------------------------------------------------------
-- Jeton des tâches planifiées (même secret Vault que purge-storage / travel-times)
create or replace function public.cron_token_ok(p_token text)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select p_token is not null
     and p_token = (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token')
$$;
revoke all on function public.cron_token_ok(text) from public, anon, authenticated;

-- Mandats archivés sans PDF figé (appelée par freeze-mandate-pdf)
create or replace function public.mandate_freeze_pending(p_token text, p_limit integer default 5)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.cron_token_ok(p_token) then raise exception 'Jeton invalide'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', m.id, 'reference', m.reference, 'organization_id', m.insurance_org_id)
                     order by m.closed_at nulls first)
      from (select id, reference, insurance_org_id, closed_at
              from mandates
             where workflow_stage = 'archived' and frozen_pdf_path is null and frozen_pdf_attempts < 3
             order by closed_at nulls first
             limit least(greatest(coalesce(p_limit, 5), 1), 20)) m), '[]'::jsonb);
end $$;
revoke all on function public.mandate_freeze_pending(text, integer) from public, anon, authenticated;

-- Résultat de la fabrication du PDF figé
create or replace function public.mandate_freeze_done(p_token text, p_mandate_id uuid, p_path text, p_error text default null)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if not public.cron_token_ok(p_token) then raise exception 'Jeton invalide'; end if;
  if p_error is null and p_path is not null then
    update mandates set frozen_pdf_path = p_path, frozen_pdf_at = now(), frozen_pdf_error = null
     where id = p_mandate_id;
  else
    update mandates set frozen_pdf_attempts = frozen_pdf_attempts + 1, frozen_pdf_error = left(p_error, 500)
     where id = p_mandate_id;
  end if;
end $$;
revoke all on function public.mandate_freeze_done(text, uuid, text, text) from public, anon, authenticated;

-- Un mandat rouvert (sortie des Archives) doit refaire son PDF figé à la prochaine archive
create or replace function public.trg_mandate_unfreeze()
returns trigger
language plpgsql
set search_path to 'public'
as $$
begin
  if old.status::text in ('closed', 'cancelled') and new.status::text not in ('closed', 'cancelled') then
    new.frozen_pdf_path := null; new.frozen_pdf_at := null;
    new.frozen_pdf_attempts := 0; new.frozen_pdf_error := null;
  end if;
  return new;
end $$;
drop trigger if exists mandate_unfreeze on public.mandates;
create trigger mandate_unfreeze before update of status on public.mandates
  for each row execute function public.trg_mandate_unfreeze();

-- ---------------------------------------------------------------------------------------------
-- Passage mensuel : archives clôturées depuis plus de p_months -> historique ; historique > 5 ans -> purge
create or replace function public.super_archive_run(p_months integer default 12, p_dry_run boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_cut     timestamptz := now() - make_interval(months => greatest(coalesce(p_months, 12), 1));
  v_moved   int := 0;
  v_wait    int := 0;
  v_purged  int := 0;
  v_by_org  jsonb;
  r         record;
begin
  -- Bloqués : éligibles mais sans PDF figé (signalés au superviseur, jamais supprimés)
  select count(*) into v_wait
    from mandates
   where workflow_stage = 'archived' and coalesce(closed_at, updated_at) < v_cut and frozen_pdf_path is null;

  select coalesce(jsonb_object_agg(org, n), '{}'::jsonb) into v_by_org
    from (select insurance_org_id::text org, count(*) n
            from mandates
           where workflow_stage = 'archived' and coalesce(closed_at, updated_at) < v_cut and frozen_pdf_path is not null
           group by 1) x;

  if not p_dry_run then
    for r in
      select m.*
        from mandates m
       where m.workflow_stage = 'archived' and coalesce(m.closed_at, m.updated_at) < v_cut
         and m.frozen_pdf_path is not null
         -- un mandat parent attend que son mandat de suite (RDFS) soit lui aussi éligible
         and not exists (select 1 from mandates c where c.parent_mandate_id = m.id
                          and not (c.workflow_stage = 'archived' and coalesce(c.closed_at, c.updated_at) < v_cut
                                   and c.frozen_pdf_path is not null))
       order by m.parent_mandate_id nulls last   -- les suites d'abord
    loop
      insert into mandate_records (
        id, organization_id, reference, insurer_file_number, insurer_id, insurer_name, mandate_type,
        status, closure_type, sinister_type, created_at, started_at, closed_at, expert_id, expert_name,
        beneficiary_last_name, beneficiary_first_name, postal_code, city, presence, consents,
        pdf_path, video_paths, purge_after)
      select r.id, r.insurance_org_id, r.reference, r.insurer_file_number, r.insurer_id,
             coalesce(i.name, nullif(r.requester_company_name, ''), 'Particulier'),
             r.mandate_type::text, r.status::text, r.closure_type,
             array_to_string(r.sinister_type, ', '),
             r.created_at, r.started_at, coalesce(r.closed_at, r.updated_at),
             r.assigned_expert_id,
             nullif(concat_ws(' ', e.first_name, e.last_name) || coalesce(' — ' || e.company_name, ''), ''),
             b.last_name, b.first_name, r.postal_code, r.city,
             (select jsonb_build_object('method', coalesce(pv.method, r.presence_method),
                                        'verified_at', coalesce(pv.verified_at, r.presence_verified_at),
                                        'verified_by', pv.verified_by, 'reason', pv.reason,
                                        'discharge_text', pv.discharge_text, 'discharge_version', pv.discharge_version)
                from (select 1) one
                left join presence_verifications pv on pv.mandate_id = r.id and pv.verified_at is not null
               where coalesce(pv.verified_at, r.presence_verified_at) is not null
               limit 1),
             coalesce((select jsonb_agg(jsonb_build_object('signatory_name', c.signatory_name, 'signatory_role', c.signatory_role,
                                                           'works', c.works, 'consent_text', c.consent_text,
                                                           'consent_version', c.consent_version, 'consented_at', c.consented_at)
                                        order by c.consented_at)
                         from destructive_consents c where c.mandate_id = r.id), '[]'::jsonb),
             r.frozen_pdf_path,
             coalesce((select array_agg(o.name order by o.name) from storage.objects o
                        where o.bucket_id = 'documents'
                          and o.name like 'archives/' || r.insurance_org_id || '/' || r.id || '/videos/%'), '{}'),
             coalesce(r.closed_at, r.updated_at) + interval '5 years'
        from (select 1) one
        left join insurers i on i.id = r.insurer_id
        left join experts e on e.id = r.assigned_expert_id
        left join beneficiaries b on b.id = r.beneficiary_id
      on conflict (id) do nothing;

      -- Photos, rapports intermédiaires et pièces jointes : intégrés au PDF figé -> suppression
      insert into storage_purge_queue (bucket, path, reason)
      select 'documents', o.name, 'super_archivage ' || r.reference
        from storage.objects o
       where o.bucket_id = 'documents' and o.name like 'rapports/' || r.id || '/%';

      -- Performance des experts conservée (fenêtre glissante), détachée du mandat
      update expert_performance_logs set mandate_id = null where mandate_id = r.id;

      -- Le mandat et ses tables techniques (notifications, verrous, liens, attributions, créneaux,
      -- rapports détaillés, médias, preuves déjà copiées) disparaissent par ON DELETE CASCADE
      delete from mandates where id = r.id;
      v_moved := v_moved + 1;
    end loop;

    -- Fin de conservation : purge définitive de l'historique de plus de 5 ans
    with gone as (
      delete from mandate_records where purge_after < now()
      returning organization_id, id, reference
    ), files as (
      insert into storage_purge_queue (bucket, path, reason)
      select 'documents', o.name, 'fin de conservation ' || g.reference
        from gone g join storage.objects o
          on o.bucket_id = 'documents' and o.name like 'archives/' || g.organization_id || '/' || g.id || '/%'
      returning 1
    )
    select count(*) into v_purged from gone;
  end if;

  insert into super_archive_runs (dry_run, moved, waiting_pdf, purged, by_org)
  values (p_dry_run, v_moved, v_wait, v_purged, v_by_org);

  return jsonb_build_object('dry_run', p_dry_run, 'cutoff', v_cut, 'moved', v_moved,
                            'eligible_by_org', v_by_org, 'waiting_pdf', v_wait, 'purged', v_purged);
end $$;
revoke all on function public.super_archive_run(integer, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Tableau de bord du superviseur
create or replace function public.super_archive_status()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare v_org uuid := public.current_user_organization_id();
begin
  if not public.is_supervisor() then raise exception 'Accès réservé au superviseur' using errcode = '42501'; end if;
  return jsonb_build_object(
    'last_run', (select jsonb_build_object('ran_at', ran_at, 'moved', coalesce((by_org->>v_org::text)::int, 0),
                                           'dry_run', dry_run)
                   from super_archive_runs where not dry_run order by ran_at desc limit 1),
    'archives_recent', (select count(*) from mandates where insurance_org_id = v_org and workflow_stage = 'archived'),
    'pdf_missing',     (select count(*) from mandates where insurance_org_id = v_org and workflow_stage = 'archived'
                                                       and frozen_pdf_path is null and frozen_pdf_attempts >= 3),
    'history_total',   (select count(*) from mandate_records where organization_id = v_org),
    'next_run',        (date_trunc('month', now()) + interval '1 month' + interval '4 days 4 hours 53 minutes'));
end $$;
revoke all on function public.super_archive_status() from public, anon;
grant execute on function public.super_archive_status() to authenticated;

-- Recherche dans l'historique (onglet « Historique » de la page Archives), RLS appliquée
create or replace function public.history_search(p_query text default null, p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql
stable
security invoker
set search_path to 'public'
as $$
declare
  v_limit  int := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset int := greatest(coalesce(p_offset, 0), 0);
  v_q      text := nullif(btrim(coalesce(p_query, '')), '');
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  return (
    with f as (
      select * from mandate_records r
       where r.organization_id = public.current_user_organization_id()
         and (v_q is null or public.search_match(
               concat_ws(' ', r.reference, r.insurer_file_number, r.insurer_name, r.beneficiary_last_name,
                         r.beneficiary_first_name, r.postal_code, r.city, r.expert_name), v_q))
    )
    select jsonb_build_object(
      'total', (select count(*) from f),
      'rows', coalesce((select jsonb_agg(to_jsonb(p) - 'organization_id' - 'presence' - 'consents' order by p.closed_at desc)
                          from (select * from f order by closed_at desc limit v_limit offset v_offset) p), '[]'::jsonb)));
end $$;
revoke all on function public.history_search(text, integer, integer) from public, anon;
grant execute on function public.history_search(text, integer, integer) to authenticated;

