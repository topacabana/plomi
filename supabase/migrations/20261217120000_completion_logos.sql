-- Page client « Compléter mon dossier » (17/12/2026) : completion_get renvoie aussi les logos
-- de la structure de gestion (organizations.logo_url) et de l'assureur (insurers.logo_url,
-- sinon logo du donneur d'ordre saisi sur le mandat). Les deux buckets de logos sont publics.
-- Rien d'autre ne change : mêmes contrôles du jeton, mêmes droits (service_role seulement).
create or replace function public.completion_get(p_token text)
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to 'public', 'extensions'
as $function$
declare v_t public.mandate_completion_tokens%rowtype; v_m public.mandates%rowtype; v_b public.beneficiaries%rowtype;
        v_org text; v_ins text; v_org_logo text; v_ins_logo text;
begin
  select * into v_t from public.mandate_completion_tokens where token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then return jsonb_build_object('ok', false, 'error', 'Lien invalide'); end if;
  if v_t.used_at is not null then return jsonb_build_object('ok', false, 'error', 'Ce formulaire a déjà été envoyé. Merci, votre gestionnaire a bien reçu vos informations.', 'done', true); end if;
  if v_t.expires_at < now() then return jsonb_build_object('ok', false, 'error', 'Ce lien a expiré. Contactez votre assureur ou l''agence pour en recevoir un nouveau.'); end if;
  select * into v_m from public.mandates where id = v_t.mandate_id;
  select * into v_b from public.beneficiaries where id = v_m.beneficiary_id;
  select name, nullif(logo_url, '') into v_org, v_org_logo from public.organizations where id = v_m.insurance_org_id;
  select name, nullif(logo_url, '') into v_ins, v_ins_logo from public.insurers where id = v_m.insurer_id;
  return jsonb_build_object('ok', true, 'reference', v_m.reference, 'insurer_file_number', v_m.insurer_file_number,
    'first_name', v_b.first_name, 'organization', v_org, 'insurer', coalesce(v_ins, nullif(v_m.requester_company_name, '')),
    'organization_logo', v_org_logo,
    'insurer_logo', coalesce(v_ins_logo, nullif(v_m.requester_logo_url, '')),
    'address', concat_ws(', ', v_m.address_line_1, nullif(concat_ws(' ', v_m.postal_code, v_m.city), '')),
    'sinister', array_to_string(v_m.sinister_type, ', '),
    'missing', public.mandate_completion_missing(v_m.id),
    'phone', coalesce(v_b.mobile_phone, v_b.landline_phone),
    'expires_at', v_t.expires_at);
end $function$;
revoke all on function public.completion_get(text) from public, anon, authenticated;
grant execute on function public.completion_get(text) to service_role;
