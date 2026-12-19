-- Rollback of 20261219006700_assignment_deadline_emails.sql
-- Stops the scheduled assignment-deadline emails and removes their schedule, functions and Vault secrets.
-- Emails already sent cannot be recalled. The Edge Function "assignment-announcement" is separate:
--   npx supabase functions delete assignment-announcement --project-ref <ref>
begin;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'assignment-announcements') then
    perform cron.unschedule('assignment-announcements');
  end if;
end $$;

delete from vault.secrets where name in ('announcement_url', 'announcement_secret');

drop function if exists private.announcement_kick();
drop function if exists public.announcement_finish(text, integer, integer, integer);
drop function if exists public.announcement_claim_due();
drop function if exists public.announcement_info(text);
drop function if exists public.announcement_recipients();
drop table if exists private.email_announcements;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'assignment-announcements')
     or to_regclass('private.email_announcements') is not null
     or to_regprocedure('public.announcement_claim_due()') is not null then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
