-- =============================================================================
-- ROLLBACK of 20261201002600 — class reminder emails off, classes back to all-day
-- =============================================================================
-- Stops the scheduler job, removes the reminder functions, the send log (its history is lost) and the two
-- Vault secrets of the reminders, and puts the 41 programme classes back to all-day where they still have the
-- 4:40 PM – 6:00 PM time this migration set (a time an admin changed is kept). The extensions pg_cron, pg_net
-- and supabase_vault stay installed (harmless; other features may use them).
-- Also remove the Edge Function: supabase functions delete class-reminders --project-ref <ref>
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'class-reminders') then
    perform cron.unschedule('class-reminders');
  end if;
end $$;

drop function if exists private.class_reminders_kick();
drop function if exists public.class_reminders_finish(jsonb);
drop function if exists public.class_reminders_claim(timestamptz, integer);
drop function if exists public.class_reminders_preview(timestamptz);
drop function if exists private.class_reminders_due(timestamptz);
drop table if exists private.class_reminder_sends;
delete from vault.secrets where name in ('class_reminders_url', 'class_reminders_secret');

update public.cohort_events e
   set start_at = ((e.start_at at time zone 'Asia/Kolkata')::date)::timestamp at time zone 'Asia/Kolkata',
       end_at   = null,
       all_day  = true
 where e.seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$'
   and not e.all_day
   and to_char(e.start_at at time zone 'Asia/Kolkata', 'HH24:MI') = '16:40'
   and to_char(e.end_at at time zone 'Asia/Kolkata', 'HH24:MI') = '18:00';

do $$
begin
  if exists (select 1 from cron.job where jobname = 'class-reminders')
     or to_regclass('private.class_reminder_sends') is not null then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
