-- Test de charge T08 : jeu de données fictif, sur le projet de test « plomi-charge » uniquement.
--   · 1 organisation gestionnaire, 1 cabinet d'experts, 1 gestionnaire ;
--   · :nb experts (expert001@charge.test…), CGU acceptées, rattachés à l'organisation ;
--   · 300 mandats sur la carte en Île-de-France + 10 mandats « disputés » (tous les experts tentent de les prendre en même temps).
-- Le mot de passe des comptes de test est tiré au hasard à chaque lancement (variable :pwd), il n'est stocké nulle part.
-- Usage : psql "$CHARGE_DB_URL" -v ON_ERROR_STOP=1 -v nb=500 -v pwd="$PWD_TEST" -f ci/charge/seed.sql
\set ON_ERROR_STOP on

begin;
-- Repartir d'un jeu propre si le script est relancé
delete from public.mandate_assignments where mandate_id in (select id from public.mandates where reference like 'CHARGE-%');
delete from public.notifications where mandate_id in (select id from public.mandates where reference like 'CHARGE-%');
delete from public.activity_logs where entity_id in (select id from public.mandates where reference like 'CHARGE-%');
delete from public.mandates where reference like 'CHARGE-%';
delete from public.org_experts where organization_id = '1c000000-0000-4000-8000-000000000001';
delete from public.experts where user_id in (select id from auth.users where email like '%@charge.test');
delete from public.user_profiles where email like '%@charge.test';
delete from auth.identities where user_id in (select id from auth.users where email like '%@charge.test');
delete from auth.users where email like '%@charge.test';

insert into public.organizations (id, name, type) values
  ('1c000000-0000-4000-8000-000000000001', 'Gestion Charge (test)', 'insurance'),
  ('1c000000-0000-4000-8000-000000000002', 'Cabinet Charge (test)', 'expert_company')
on conflict (id) do nothing;

-- Comptes : 1 gestionnaire + :nb experts, e-mail confirmé, connexion par mot de passe
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        confirmation_token, recovery_token, email_change, email_change_token_new)
select '00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated', e,
       extensions.crypt(:'pwd', extensions.gen_salt('bf', 4)), now(),
       '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', ''
  from (select 'gestionnaire@charge.test' e
        union all
        select 'expert' || lpad(i::text, 3, '0') || '@charge.test' from generate_series(1, :nb) i) x;

insert into auth.identities (id, provider_id, user_id, identity_data, provider, created_at, updated_at, last_sign_in_at)
select gen_random_uuid(), u.id::text, u.id, jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true),
       'email', now(), now(), now()
  from auth.users u where u.email like '%@charge.test';

insert into public.user_profiles (id, email, role, organization_id, is_supervisor)
select u.id, u.email,
       (case when u.email like 'gestionnaire%' then 'gestionnaire_assurance' else 'expert' end)::app_role,
       case when u.email like 'gestionnaire%' then '1c000000-0000-4000-8000-000000000001'::uuid
            else '1c000000-0000-4000-8000-000000000002'::uuid end,
       u.email like 'gestionnaire%'
  from auth.users u where u.email like '%@charge.test'
on conflict (id) do update set role = excluded.role, organization_id = excluded.organization_id, is_supervisor = excluded.is_supervisor;

-- Experts dispersés en Île-de-France, CGU en vigueur acceptées
insert into public.experts (user_id, organization_id, company_name, first_name, last_name, status_experts,
                            cgu_version, cgu_accepted_at, latitude, longitude, postal_code, city)
select u.id, '1c000000-0000-4000-8000-000000000002', 'Expert ' || split_part(u.email, '@', 1), 'Expert',
       split_part(u.email, '@', 1), 'connecte', (select version from public.cgu_versions where is_current), now(),
       48.70 + random() * 0.35, 2.05 + random() * 0.55, '75001', 'Paris'
  from auth.users u where u.email like 'expert%@charge.test';

insert into public.org_experts (organization_id, expert_id)
select '1c000000-0000-4000-8000-000000000001', e.id from public.experts e
  join auth.users u on u.id = e.user_id where u.email like 'expert%@charge.test'
on conflict do nothing;

insert into public.beneficiaries (id, organization_id, first_name, last_name, mobile_phone)
values ('1c000000-0000-4000-8000-0000000000b1', '1c000000-0000-4000-8000-000000000001', 'Client', 'Charge', '0600000000')
on conflict (id) do nothing;

-- 300 mandats sur la carte + 10 mandats disputés (CHARGE-D01 … CHARGE-D10)
insert into public.mandates (reference, insurance_org_id, created_by_user_id, beneficiary_id, mandate_type,
                             address_line_1, postal_code, city, status, visible_on_map, drop_at, latitude, longitude)
select case when i <= 10 then 'CHARGE-D' || lpad(i::text, 2, '0') else 'CHARGE-' || lpad(i::text, 3, '0') end,
       '1c000000-0000-4000-8000-000000000001', (select id from auth.users where email = 'gestionnaire@charge.test'),
       '1c000000-0000-4000-8000-0000000000b1', (array['rdf','rdfs','visio'])[1 + (i % 3)]::mandate_type,
       i || ' rue de la Charge', '75001', 'Paris', 'dropped', true, now(),
       48.70 + random() * 0.35, 2.05 + random() * 0.55
  from generate_series(1, 310) i;

commit;

select 'Jeu de charge : ' || (select count(*) from public.experts e join auth.users u on u.id = e.user_id where u.email like '%@charge.test')
       || ' experts, ' || (select count(*) from public.mandates where reference like 'CHARGE-%' and visible_on_map) || ' mandats sur la carte' as bilan;
