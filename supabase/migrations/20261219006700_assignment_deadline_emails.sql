-- =============================================================================
-- 20261219006700 — Scheduled assignment-deadline announcement emails
-- =============================================================================
-- Run AFTER 20261218006600. Single transaction; re-runnable.
--
-- Three announcement emails about the Module 1 assignment deadline and the jury presentation, to every registered
-- student: Sat 19 Dec 6:00 PM, Sun 20 Dec 10:00 AM and Mon 21 Dec 10:00 AM IST. Sent by the Edge Function
-- "assignment-announcement".
--
--   private.email_announcements          one row per scheduled email (key, assignment, send time, and once sent:
--                                        when, to how many, failed batches). Each row is sent at most once.
--   public.announcement_recipients()     service_role: registered students (confirmed email, not deleted, not
--                                        suspended, not admins). One row per address.
--   public.announcement_info(key)        service_role: one row's send time, assignment title / module and deadline
--                                        (for samples and counts; changes nothing).
--   public.announcement_claim_due()      service_role: claims the next email that is due (marks it claimed, so it is
--                                        never sent twice) and returns it with the assignment title and deadline.
--   public.announcement_finish(...)      service_role: records the result of a claimed email.
--   private.announcement_kick()          pg_cron job "assignment-announcements", every minute: when an email is due,
--                                        calls the Edge Function with the URL and shared secret from Vault
--                                        (announcement_url, announcement_secret). WITHOUT THOSE VAULT SECRETS IT DOES
--                                        NOTHING, so applying this migration sends nothing by itself.
--
-- "Due" = not claimed yet, send time reached, at most 4 hours late, and before the assignment deadline. An email that
-- misses that window is never sent (no late surprises).
--
-- ROLLBACK: supabase/rollback/20261219006700_assignment_deadline_emails.down.sql
-- =============================================================================

begin;

create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net;
create extension if not exists supabase_vault;

-- 1. The schedule ---------------------------------------------------------------------------------------------------
create table if not exists private.email_announcements (
  key            text        primary key check (key ~ '^[a-z0-9][a-z0-9-]{1,60}$'),
  assignment_id  text        not null references private.assignments(id),
  send_at        timestamptz not null,
  claimed_at     timestamptz,
  sent_at        timestamptz,
  recipients     integer,
  sent           integer,
  failed_batches integer,
  created_at     timestamptz not null default now()
);
comment on table private.email_announcements is
  'Scheduled announcement emails (Edge Function assignment-announcement). Each row is claimed and sent at most once.';
alter table private.email_announcements enable row level security;
revoke all on table private.email_announcements from public, anon, authenticated;

insert into private.email_announcements (key, assignment_id, send_at)
select v.key, 'm1-assignment', v.send_at
  from (values ('m1-deadline-2026-12-19', timestamptz '2026-12-19 18:00:00+05:30'),
               ('m1-deadline-2026-12-20', timestamptz '2026-12-20 10:00:00+05:30'),
               ('m1-deadline-2026-12-21', timestamptz '2026-12-21 10:00:00+05:30')) v(key, send_at)
 where exists (select 1 from private.assignments a where a.id = 'm1-assignment')
on conflict (key) do nothing;

-- 2. Recipients -----------------------------------------------------------------------------------------------------
create or replace function public.announcement_recipients()
returns table (email text)
language sql
stable
security definer
set search_path = ''
as $$
  select distinct lower(u.email)
    from public.student_registrations r
    join auth.users u on u.id = r.user_id
   where u.email is not null and u.email <> '' and u.email_confirmed_at is not null and u.deleted_at is null
     and not exists (select 1 from public.student_suspensions s where s.user_id = r.user_id)
     and not exists (select 1 from private.admin_users a where a.user_id = r.user_id);
$$;
comment on function public.announcement_recipients() is
  'service_role (Edge Function assignment-announcement): every registered student (confirmed email, not suspended, not an admin).';
revoke all on function public.announcement_recipients() from public, anon, authenticated;
grant execute on function public.announcement_recipients() to service_role;

-- 3. One email's details (no change) ----------------------------------------------------------------------------------
create or replace function public.announcement_info(p_key text)
returns table (key text, send_at timestamptz, sent_at timestamptz, title text, module_number integer, due_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select e.key, e.send_at, e.sent_at, a.title, a.module_id - 1, private.assignment_base_due(a.id)
    from private.email_announcements e
    join private.assignments a on a.id = e.assignment_id
   where e.key = p_key;
$$;
comment on function public.announcement_info(text) is
  'service_role: one scheduled announcement with its assignment title, module number and deadline (exclusive instant).';
revoke all on function public.announcement_info(text) from public, anon, authenticated;
grant execute on function public.announcement_info(text) to service_role;

-- 4. Claim the next due email (at most once) ---------------------------------------------------------------------------
create or replace function public.announcement_claim_due()
returns table (key text, send_at timestamptz, title text, module_number integer, due_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
begin
  select e.key into v_key
    from private.email_announcements e
   where e.claimed_at is null
     and e.send_at <= now()
     and now() < e.send_at + interval '4 hours'
     and now() < coalesce(private.assignment_base_due(e.assignment_id), 'infinity'::timestamptz)
   order by e.send_at
   limit 1
   for update skip locked;
  if v_key is null then
    return;
  end if;
  update private.email_announcements set claimed_at = now() where private.email_announcements.key = v_key;
  return query
    select e.key, e.send_at, a.title, a.module_id - 1, private.assignment_base_due(a.id)
      from private.email_announcements e
      join private.assignments a on a.id = e.assignment_id
     where e.key = v_key;
end;
$$;
comment on function public.announcement_claim_due() is
  'service_role: claims the earliest due announcement (send time reached, at most 4 hours late, before the deadline) so it is sent only once.';
revoke all on function public.announcement_claim_due() from public, anon, authenticated;
grant execute on function public.announcement_claim_due() to service_role;

create or replace function public.announcement_finish(p_key text, p_recipients integer, p_sent integer, p_failed_batches integer)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.email_announcements
     set sent_at = now(), recipients = p_recipients, sent = p_sent, failed_batches = p_failed_batches
   where key = p_key and claimed_at is not null and sent_at is null;
$$;
comment on function public.announcement_finish(text, integer, integer, integer) is
  'service_role: records the result of a claimed announcement.';
revoke all on function public.announcement_finish(text, integer, integer, integer) from public, anon, authenticated;
grant execute on function public.announcement_finish(text, integer, integer, integer) to service_role;

-- 5. Scheduler -------------------------------------------------------------------------------------------------------
create or replace function private.announcement_kick()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url    text;
  v_secret text;
begin
  if not exists (select 1 from private.email_announcements e
                  where e.claimed_at is null
                    and e.send_at <= now()
                    and now() < e.send_at + interval '4 hours'
                    and now() < coalesce(private.assignment_base_due(e.assignment_id), 'infinity'::timestamptz)) then
    return null;   -- nothing due: no call
  end if;
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'announcement_url';
  select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'announcement_secret';
  if v_url is null or v_secret is null then
    return null;   -- sending not switched on in this environment
  end if;
  return net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-announce-secret', v_secret),
    body := '{"mode":"due"}'::jsonb,
    timeout_milliseconds := 60000);
end;
$$;
comment on function private.announcement_kick() is
  'Called every minute by pg_cron job assignment-announcements: when an announcement is due, calls the assignment-announcement Edge Function (URL and secret from Vault).';
revoke all on function private.announcement_kick() from public, anon, authenticated;

select cron.schedule('assignment-announcements', '* * * * *', 'select private.announcement_kick()');

-- 6. Self-checks -----------------------------------------------------------------------------------------------------
do $$
begin
  if has_function_privilege('authenticated', 'public.announcement_recipients()', 'execute')
     or has_function_privilege('anon', 'public.announcement_recipients()', 'execute')
     or has_function_privilege('authenticated', 'public.announcement_info(text)', 'execute')
     or has_function_privilege('anon', 'public.announcement_info(text)', 'execute')
     or has_function_privilege('authenticated', 'public.announcement_claim_due()', 'execute')
     or has_function_privilege('anon', 'public.announcement_claim_due()', 'execute')
     or has_function_privilege('authenticated', 'public.announcement_finish(text,integer,integer,integer)', 'execute')
     or has_function_privilege('anon', 'public.announcement_finish(text,integer,integer,integer)', 'execute')
     or has_function_privilege('authenticated', 'private.announcement_kick()', 'execute') then
    raise exception 'grants too wide';
  end if;
  if has_table_privilege('authenticated', 'private.email_announcements', 'select') then
    raise exception 'table grants too wide';
  end if;
  if (select count(*) from cron.job where jobname = 'assignment-announcements' and schedule = '* * * * *' and active) <> 1 then
    raise exception 'scheduler job missing';
  end if;
  if (select count(*) from private.email_announcements where key like 'm1-deadline-2026-12-%') <> 3 then
    raise exception 'expected 3 scheduled Module 1 deadline emails';
  end if;
end $$;

commit;
