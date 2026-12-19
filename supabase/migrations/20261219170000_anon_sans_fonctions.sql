-- 19/12/2026 : plus aucune fonction exécutable par anon.
-- 26 fonctions gardaient le droit EXECUTE accordé par défaut à PUBLIC (donc à anon) :
-- 20 utilitaires sans privilège (formats, recherche, CSV, libellés) et 6 fonctions de déclencheur.
-- Aucune n'est SECURITY DEFINER et aucune règle RLS, vue, contrainte ou index ne les utilise :
-- on retire le droit à PUBLIC et à anon, et on le donne explicitement aux rôles connectés et au service.
do $$
declare
  f text;
  sigs text[] := array[
    'activity_label(text, jsonb, jsonb)', 'coverage_zone_departments(text)', 'csv_import_fields()',
    'csv_import_row_errors(jsonb)', 'csv_normalize(text)', 'csv_parse(text, text)', 'csv_to_date(text)',
    'csv_to_datetime(text)', 'dashboard_duration(interval)', 'destructive_consent_text()',
    'is_off_process_transition(mandate_status, mandate_status)', 'is_valid_email(text)', 'is_valid_phone(text)',
    'normalize_digits(text)', 'normalize_email(text)', 'normalize_phone(text)', 'presence_discharge_text()',
    'rgpd_initials(text, text)', 'search_fold(text)', 'search_match(text, text)',
    'trg_beneficiaries_formats()', 'trg_mandate_beneficiary_guard_insert()', 'trg_mandate_completion()',
    'trg_mandate_completion_guard()', 'trg_mandate_unfreeze()', 'trg_mandates_formats()'];
begin
  foreach f in array sigs loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end $$;
