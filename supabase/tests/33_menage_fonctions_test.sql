-- Ménage du 15/12/2026 : les fonctions inutilisées ont disparu, celles qui les remplacent restent.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(13);

select hasnt_function('public', 'expert_submit_report', 'expert_submit_report supprimée');
select hasnt_function('public', 'geocode_save', 'geocode_save supprimée');
select hasnt_function('public', 'get_rapport_preview_data', 'get_rapport_preview_data supprimée');
select hasnt_function('public', 'get_complete_schema', 'get_complete_schema supprimée');
select hasnt_function('public', 'get_experts_by_profile', 'get_experts_by_profile supprimée');
select hasnt_function('public', 'current_user_role', 'current_user_role supprimée');
select hasnt_function('public', 'geo_km', 'geo_km supprimée');
select hasnt_function('public', 'mandate_closure_label', 'mandate_closure_label supprimée');
select hasnt_function('public', 'delete_plo_strategy', 'delete_plo_strategy supprimée');
select hasnt_function('public', 'increment_redrop_count', 'increment_redrop_count supprimée');

select has_function('public', 'expert_send_report', 'expert_send_report toujours là');
select has_function('public', 'geocode_save_place', 'geocode_save_place toujours là');
select has_function('public', 'save_plo_strategy', 'save_plo_strategy toujours là');

select * from finish();
rollback;
