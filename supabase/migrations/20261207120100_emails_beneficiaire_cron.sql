-- Envoi des e-mails bénéficiaire : chaque minute, seulement s'il y a des e-mails en attente.
select cron.unschedule('beneficiary_mail') where exists (select 1 from cron.job where jobname = 'beneficiary_mail');
select cron.schedule('beneficiary_mail', '* * * * *', $c$
  select net.http_post(
    url := 'https://ybbzfedbdjgcahqajltm.supabase.co/functions/v1/beneficiary-mail',
    headers := '{"Content-Type":"application/json"}'::jsonb,
    body := jsonb_build_object('token', (select decrypted_secret from vault.decrypted_secrets where name = 'travel_cron_token')),
    timeout_milliseconds := 120000)
  where exists (select 1 from public.beneficiary_email_outbox where status = 'pending' and attempts < 3)
$c$);
