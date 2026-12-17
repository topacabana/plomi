begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions, tests;
select plan(1);
select diag('DEFDEB ' || encode(convert_to(pg_get_functiondef(x::regprocedure),'UTF8'),'base64'))
from unnest(array['archives_page(text,text,uuid,text,text,integer,integer)','auto_suspend_overdue_mandates()','beneficiary_outbox_done(text,uuid,text,text)','beneficiary_outbox_pending(text,integer)','check_mandate_requester(uuid)','completion_submit(text,jsonb)','coverage_bundle()','coverage_dashboard(integer)','coverage_growth()','csv_import_analyze(text,text,text)','csv_import_build(jsonb)','csv_import_commit(jsonb)','dashboard_bundle()','expert_abandon_internal(uuid,text,text)','expert_erase(uuid)','expert_send_report(uuid,text,jsonb,text[],text,smallint[])','expert_suspend_internal(uuid,text,uuid,uuid)','insurer_save_form(uuid,text,text,text,text,text,text,text,text,text,text,text)','is_valid_phone(text)','manager_broadcast(text,text,text,uuid[],boolean,boolean,uuid[])','manager_create_rdfs_followup(uuid,text,uuid,uuid[])','manager_dashboard()','manager_rdfs_links(uuid)','manager_reassign_mandate(uuid,uuid,text)','manager_redrop_mandate(uuid,text,text,uuid[],uuid,jsonb,boolean)','recalculate_expert_kpis(uuid)','retention_sweep(boolean)','save_mandate_form(uuid,jsonb,boolean,uuid[],boolean)','storage_queue_url(text,text)','super_archive_run(integer,boolean)','supervisor_archive_mandates(timestamp with time zone,boolean)','supervisor_remove_manager(uuid)','transition_mandate_status(uuid,mandate_status,uuid,text,assignment_type,uuid[])','trg_notify_expert_assignment()','trg_notify_status_transition()']) x;
select pass('definitions');
select * from finish();
rollback;
