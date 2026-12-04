-- Super archivage : tâches planifiées (à appliquer APRÈS le déploiement de freeze-mandate-pdf et un test réussi)
-- ---------------------------------------------------------------------------------------------
-- Tâches planifiées
-- PDF figé : toutes les 15 minutes (5 mandats par passage)
select cron.unschedule('freeze_mandate_pdf') where exists (select 1 from cron.job where jobname = 'freeze_mandate_pdf');
select cron.schedule('freeze_mandate_pdf', '7,22,37,52 * * * *', $cron$
  select net.http_post(
    url := 'https://ybbzfedbdjgcahqajltm.supabase.co/functions/v1/freeze-mandate-pdf',
    headers := '{"Content-Type":"application/json"}'::jsonb,
    body := jsonb_build_object('token', (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token')),
    timeout_milliseconds := 120000)
$cron$);

-- Super archivage : le 5 de chaque mois à 04:53 (après retention_sweep du 1er)
select cron.unschedule('super_archive') where exists (select 1 from cron.job where jobname = 'super_archive');
select cron.schedule('super_archive', '53 4 5 * *', $cron$ select public.super_archive_run(12, false) $cron$);
