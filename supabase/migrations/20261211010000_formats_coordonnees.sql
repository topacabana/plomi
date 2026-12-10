-- Contrôle des formats de coordonnées (11/12/2026), côté base : il couvre le formulaire
-- de création, l'import CSV et le formulaire client.
-- Principe : on nettoie d'abord (espaces, points, tirets), puis on vérifie.
-- Un champ vide est toujours accepté. Une valeur inchangée n'est jamais re-contrôlée,
-- pour ne bloquer aucune donnée existante ni l'anonymisation (qui met les champs à null).

-- 1. Fonctions utilitaires ---------------------------------------------------------

create or replace function public.normalize_phone(p text)
 returns text language sql immutable set search_path to 'public' as $$
  select case
    when nullif(btrim(coalesce(p, '')), '') is null then null
    else regexp_replace(regexp_replace(btrim(p), '[\s.\-()/]', '', 'g'), '^00', '+')
  end
$$;

create or replace function public.is_valid_phone(p text)
 returns boolean language sql immutable set search_path to 'public' as $$
  -- France : 0X + 8 chiffres ou +33 ; international : + et 8 à 15 chiffres
  select p is null or p ~ '^(0[1-9][0-9]{8}|\+33[1-9][0-9]{8}|\+[1-9][0-9]{7,14})$'
$$;

create or replace function public.normalize_email(p text)
 returns text language sql immutable set search_path to 'public' as $$
  select nullif(lower(btrim(coalesce(p, ''))), '')
$$;

create or replace function public.is_valid_email(p text)
 returns boolean language sql immutable set search_path to 'public' as $$
  select p is null or p ~* '^[^@\s]+@[^@\s]+\.[a-z]{2,}$'
$$;

create or replace function public.normalize_digits(p text)
 returns text language sql immutable set search_path to 'public' as $$
  select nullif(regexp_replace(coalesce(p, ''), '\s', '', 'g'), '')
$$;

-- 2. Bénéficiaires ------------------------------------------------------------------

create or replace function public.trg_beneficiaries_formats()
 returns trigger language plpgsql set search_path to 'public' as $$
begin
  new.mobile_phone   := public.normalize_phone(new.mobile_phone);
  new.landline_phone := public.normalize_phone(new.landline_phone);
  new.email          := public.normalize_email(new.email);

  if (tg_op = 'INSERT' or new.mobile_phone is distinct from public.normalize_phone(old.mobile_phone))
     and not public.is_valid_phone(new.mobile_phone) then
    raise exception 'Téléphone 1 du bénéficiaire invalide : « % » (attendu : 06 12 34 56 78 ou +33 6 12 34 56 78)', new.mobile_phone
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.landline_phone is distinct from public.normalize_phone(old.landline_phone))
     and not public.is_valid_phone(new.landline_phone) then
    raise exception 'Téléphone 2 du bénéficiaire invalide : « % » (attendu : 01 23 45 67 89 ou +33 1 23 45 67 89)', new.landline_phone
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.email is distinct from public.normalize_email(old.email))
     and not public.is_valid_email(new.email) then
    raise exception 'E-mail du bénéficiaire invalide : « % » (attendu : nom@domaine.fr)', new.email
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists beneficiaries_formats on public.beneficiaries;
create trigger beneficiaries_formats
  before insert or update of mobile_phone, landline_phone, email on public.beneficiaries
  for each row execute function public.trg_beneficiaries_formats();

-- 3. Mandats ------------------------------------------------------------------------

create or replace function public.trg_mandates_formats()
 returns trigger language plpgsql set search_path to 'public' as $$
begin
  new.postal_code             := public.normalize_digits(new.postal_code);
  new.requester_siret         := public.normalize_digits(new.requester_siret);
  new.callback_phone          := public.normalize_phone(new.callback_phone);
  new.secondary_contact_mobile := public.normalize_phone(new.secondary_contact_mobile);
  new.secondary_contact_phone := public.normalize_phone(new.secondary_contact_phone);
  new.requester_contact_phone := public.normalize_phone(new.requester_contact_phone);
  new.requester_contact_email := public.normalize_email(new.requester_contact_email);

  if (tg_op = 'INSERT' or new.postal_code is distinct from public.normalize_digits(old.postal_code))
     and new.postal_code is not null and new.postal_code !~ '^[0-9]{5}$' then
    raise exception 'Code postal invalide : « % » (attendu : 5 chiffres, ex. 92120)', new.postal_code
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.requester_siret is distinct from public.normalize_digits(old.requester_siret))
     and new.requester_siret is not null and new.requester_siret !~ '^[0-9]{14}$' then
    raise exception 'SIRET invalide : « % » (attendu : 14 chiffres)', new.requester_siret
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.secondary_contact_mobile is distinct from public.normalize_phone(old.secondary_contact_mobile))
     and not public.is_valid_phone(new.secondary_contact_mobile) then
    raise exception 'Téléphone 1 du conjoint ou de la procuration invalide : « % »', new.secondary_contact_mobile
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.secondary_contact_phone is distinct from public.normalize_phone(old.secondary_contact_phone))
     and not public.is_valid_phone(new.secondary_contact_phone) then
    raise exception 'Téléphone 2 du conjoint ou de la procuration invalide : « % »', new.secondary_contact_phone
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.requester_contact_phone is distinct from public.normalize_phone(old.requester_contact_phone))
     and not public.is_valid_phone(new.requester_contact_phone) then
    raise exception 'Téléphone du contact demandeur invalide : « % »', new.requester_contact_phone
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.callback_phone is distinct from public.normalize_phone(old.callback_phone))
     and not public.is_valid_phone(new.callback_phone) then
    raise exception 'Téléphone de rappel invalide : « % »', new.callback_phone
      using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.requester_contact_email is distinct from public.normalize_email(old.requester_contact_email))
     and not public.is_valid_email(new.requester_contact_email) then
    raise exception 'E-mail du contact demandeur invalide : « % »', new.requester_contact_email
      using errcode = '23514';
  end if;
  return new;
end $$;

drop trigger if exists mandates_formats on public.mandates;
create trigger mandates_formats
  before insert or update of postal_code, requester_siret, callback_phone, secondary_contact_mobile,
                             secondary_contact_phone, requester_contact_phone, requester_contact_email
  on public.mandates
  for each row execute function public.trg_mandates_formats();

-- 4. Import CSV : les erreurs de format apparaissent dès la prévisualisation ---------

create or replace function public.csv_import_row_errors(p_data jsonb)
 returns text[]
 language sql
 immutable
 set search_path to 'public'
as $function$
  select array_remove(array[
    case when coalesce(p_data->>'mandate_type', '') not in ('rdf', 'rdfs', 'visio') then 'Type de mandat manquant ou inconnu' end,
    case when nullif(btrim(coalesce(p_data->>'address_line_1', '')), '') is null then 'Adresse manquante' end,
    case when nullif(btrim(coalesce(p_data->>'postal_code', '')), '') is null
          and nullif(btrim(coalesce(p_data->>'city', '')), '') is null then 'Code postal ou ville manquant' end,
    case when nullif(btrim(coalesce(p_data#>>'{beneficiary,last_name}', '')), '') is null then 'Nom du bénéficiaire manquant' end,
    case when nullif(btrim(coalesce(p_data#>>'{beneficiary,first_name}', '')), '') is null then 'Prénom du bénéficiaire manquant' end,
    case when nullif(btrim(coalesce(p_data#>>'{beneficiary,mobile_phone}', '')), '') is null
          and nullif(btrim(coalesce(p_data#>>'{beneficiary,landline_phone}', '')), '') is null
          and nullif(btrim(coalesce(p_data#>>'{beneficiary,email}', '')), '') is null
         then 'Coordonnées du bénéficiaire manquantes (téléphone ou e-mail)' end,
    case when public.normalize_digits(p_data->>'postal_code') !~ '^[0-9]{5}$' then 'Code postal invalide (5 chiffres)' end,
    case when not public.is_valid_phone(public.normalize_phone(p_data#>>'{beneficiary,mobile_phone}')) then 'Téléphone 1 invalide' end,
    case when not public.is_valid_phone(public.normalize_phone(p_data#>>'{beneficiary,landline_phone}')) then 'Téléphone 2 invalide' end,
    case when not public.is_valid_email(public.normalize_email(p_data#>>'{beneficiary,email}')) then 'E-mail invalide' end
  ], null);
$function$;
