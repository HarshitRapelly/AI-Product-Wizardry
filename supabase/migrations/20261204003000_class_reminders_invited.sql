-- =============================================================================
-- 20261204003000 — Class reminders also go to allowed emails that have not registered (or applied) yet
-- =============================================================================
-- Run AFTER 20261204002900. Single transaction; re-runnable.
--
-- WHAT IT CHANGES
--   * private.class_reminder_sends: a reminder is for a student / admin (user_id), an application (application_id)
--     OR an allowed email (invited_email, new column) — exactly one. Each allowed email gets each reminder once.
--   * private.class_reminders_due: recipients are students, admins and pending / approved applications (all as
--     before) PLUS every email on private.registration_allowlist that has not registered yet and has no pending /
--     approved application (those are reminded as applicants). Not: emails of admins or suspended accounts.
--     Nobody gets the same reminder twice, also after registering in between (matched by email across all rows).
--   * public.class_reminders_claim: records and returns them too; new result column "invited" so the email can
--     show a "Register now" button and say why it was received.
--
--   * Windows: the same-day reminder moves to 3:00 PM (1 h 40 min before a 4:40 PM class; was 2:45 PM) and the
--     1-day reminder runs until then. The 2-days and 1-day reminders stay at 4:40 PM.
--
-- NOT CHANGED: retries, finish, the scheduler.
--
-- ROLLBACK: supabase/rollback/20261204003000_class_reminders_invited.down.sql (restores 20261204002900)
-- VERIFY:   supabase/tests/20261204003000_class_reminders_invited_readonly_verification.sql
-- TESTS:    supabase/tests/class_reminders_invited_checks.sql (+ the other class_reminders_* suites)
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'private' and table_name = 'class_reminder_sends' and column_name = 'application_id')
     or pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) not like '%admins as (%' then
    raise exception '20261204002700 and 20261204002900 must be applied before 20261204003000';
  end if;
end $$;

-- 1. Send log: third kind of recipient --------------------------------------------------------
alter table private.class_reminder_sends
  add column if not exists invited_email text references private.registration_allowlist (email) on delete cascade;
alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_one_recipient;
alter table private.class_reminder_sends
  add constraint class_reminder_sends_one_recipient check (num_nonnulls(user_id, application_id, invited_email) = 1);
create unique index if not exists class_reminder_sends_once_invited
  on private.class_reminder_sends (event_id, class_start_at, kind, invited_email) where invited_email is not null;
comment on column private.class_reminder_sends.invited_email is
  'Set (instead of user_id / application_id) for a reminder sent to an allowed email that has not registered or applied yet.';

-- 2. Due reminders ------------------------------------------------------------------------------
drop function if exists public.class_reminders_claim(timestamptz, integer);
drop function if exists private.class_reminders_due(timestamptz);
create function private.class_reminders_due(p_now timestamptz)
returns table (event_id bigint, class_start_at timestamptz, class_end_at timestamptz, title text, location text,
               kind text, user_id uuid, application_id bigint, invited_email text)
language sql
stable
security definer
set search_path = ''
as $$
  with k (kind, hi, lo) as (values ('48h', 2880, 1440), ('24h', 1440, 100), ('2h', 100, 0)),   -- minutes before the start
  classes as (
    select e.id, e.start_at, e.end_at, e.title, e.location, e.learning_mode, k.kind
      from public.cohort_events e
      join k on e.start_at - make_interval(mins => k.hi) <= p_now
            and p_now < e.start_at - make_interval(mins => k.lo)
     where e.is_published and e.category = 'live_session' and not e.all_day and e.start_at > p_now
  ),
  students as (
    select r.user_id, lower(u.email) as email, coalesce(r.learning_mode, 'offline') as learning_mode
      from public.student_registrations r
      join auth.users u on u.id = r.user_id
     where u.email is not null and u.email_confirmed_at is not null and u.deleted_at is null
       and not exists (select 1 from public.student_suspensions s where s.user_id = r.user_id)
       and not exists (select 1 from private.admin_users a where a.user_id = r.user_id)
  ),
  admins as (
    select ad.user_id, lower(u.email) as email, null::text as learning_mode
      from private.admin_users ad
      join auth.users u on u.id = ad.user_id
     where u.email is not null and u.email_confirmed_at is not null and u.deleted_at is null
  ),
  applicants as (
    select a.id as application_id, a.email, coalesce(a.details ->> 'learning_mode', 'offline') as learning_mode
      from private.registration_applications a
     where a.status in ('pending', 'approved')
       and not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id
                        where lower(u.email) = a.email)
       and not exists (select 1 from auth.users u join private.admin_users ad on ad.user_id = u.id
                        where lower(u.email) = a.email)
       and not exists (select 1 from auth.users u join public.student_suspensions s on s.user_id = u.id
                        where lower(u.email) = a.email)
  ),
  invited as (
    -- 20261204003000: allowed emails (this batch's list) that have not registered or applied yet
    select l.email, 'offline'::text as learning_mode
      from private.registration_allowlist l
     where not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id
                        where lower(u.email) = l.email)
       and not exists (select 1 from auth.users u join private.admin_users ad on ad.user_id = u.id
                        where lower(u.email) = l.email)
       and not exists (select 1 from auth.users u join public.student_suspensions s on s.user_id = u.id
                        where lower(u.email) = l.email)
       and not exists (select 1 from private.registration_applications a
                        where a.email = l.email and a.status in ('pending', 'approved'))
  ),
  recipients as (
    select s.user_id, null::bigint as application_id, null::text as invited_email, s.email, s.learning_mode from students s
    union all
    select ad.user_id, null::bigint, null::text, ad.email, ad.learning_mode from admins ad
    union all
    select null::uuid, ap.application_id, null::text, ap.email, ap.learning_mode from applicants ap
    union all
    select null::uuid, null::bigint, i.email, i.email, i.learning_mode from invited i
  )
  select c.id, c.start_at, c.end_at, c.title, c.location, c.kind, r.user_id, r.application_id, r.invited_email
    from classes c
    join recipients r on (c.learning_mode is null or r.learning_mode is null or r.learning_mode = c.learning_mode)
   where not exists (
     -- already recorded for this person, under any kind of row (matched by email as well)
     select 1
       from private.class_reminder_sends x
       left join auth.users xu on xu.id = x.user_id
       left join private.registration_applications xa on xa.id = x.application_id
      where x.event_id = c.id and x.class_start_at = c.start_at and x.kind = c.kind
        and (x.user_id = r.user_id or x.application_id = r.application_id or x.invited_email = r.email
             or lower(xu.email) = r.email or xa.email = r.email));
$$;
comment on function private.class_reminders_due(timestamptz) is
  'Reminders due at p_now and not yet recorded: (class, class time, kind, student / admin OR application OR allowed email). Windows: 48h 48 h–24 h, 24h 24 h–1 h 40 min, 2h (same day) 1 h 40 min–start (3:00 PM for a 4:40 PM class).';
revoke all on function private.class_reminders_due(timestamptz) from public, anon, authenticated;

-- 3. Preview (unchanged definition; recreated to bind to the new due function) ------------------
create or replace function public.class_reminders_preview(p_now timestamptz default null)
returns table (event_id bigint, title text, class_start_at timestamptz, class_end_at timestamptz, location text,
               kind text, recipients integer)
language sql
stable
security definer
set search_path = ''
as $$
  select d.event_id, d.title, d.class_start_at, d.class_end_at, d.location, d.kind, count(*)::integer
    from private.class_reminders_due(coalesce(p_now, now())) d
   group by d.event_id, d.title, d.class_start_at, d.class_end_at, d.location, d.kind
   order by d.class_start_at, d.kind;
$$;

-- 4. Claim: records and returns allowed-email reminders too (new column "invited") --------------
create function public.class_reminders_claim(p_now timestamptz default null, p_limit integer default 900)
returns table (send_id bigint, kind text, email text, full_name text, title text, class_start_at timestamptz,
               class_end_at timestamptz, location text, applicant boolean, invited boolean)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_now timestamptz := coalesce(p_now, now());
  v_ids bigint[];
begin
  if p_limit is null or p_limit not between 1 and 1000 then
    raise exception 'invalid_limit' using errcode = '22023';
  end if;
  with retry as (
    update private.class_reminder_sends x
       set status = 'sending', attempts = x.attempts + 1, error = null, updated_at = now()
     where x.status = 'failed' and x.attempts < 3
       and exists (select 1
                     from public.cohort_events e
                     join (values ('48h', 2880, 1440), ('24h', 1440, 100), ('2h', 100, 0)) k (kind, hi, lo) on k.kind = x.kind
                    where e.id = x.event_id and e.start_at = x.class_start_at and e.is_published
                      and e.start_at - make_interval(mins => k.hi) <= v_now
                      and v_now < e.start_at - make_interval(mins => k.lo))
    returning x.id
  ), fresh as (
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id, application_id, invited_email)
    select d.event_id, d.class_start_at, d.kind, d.user_id, d.application_id, d.invited_email
      from private.class_reminders_due(v_now) d
     order by d.class_start_at, d.kind, d.user_id nulls last, d.application_id nulls last, d.invited_email
     limit p_limit
    on conflict do nothing
    returning id
  )
  select coalesce(array_agg(z.id), '{}') into v_ids
    from (select id from retry union all select id from fresh) z;

  return query
  select x.id, x.kind,
         case when x.user_id is not null then u.email::text
              when x.application_id is not null then a.email
              else x.invited_email end,
         case when x.user_id is not null then p.full_name
              when x.application_id is not null then a.full_name end,
         e.title, e.start_at, e.end_at, e.location,
         x.application_id is not null,
         x.invited_email is not null
    from private.class_reminder_sends x
    join public.cohort_events e on e.id = x.event_id
    left join auth.users u on u.id = x.user_id
    left join public.profiles p on p.id = x.user_id
    left join private.registration_applications a on a.id = x.application_id
   where x.id = any (v_ids)
   order by x.id;
end;
$$;
comment on function public.class_reminders_claim(timestamptz, integer) is
  'Edge Function only: records due reminders as sending and returns them (address, name, class; applicant / invited = why the person gets it).';

revoke all on function public.class_reminders_preview(timestamptz) from public, anon, authenticated;
revoke all on function public.class_reminders_claim(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.class_reminders_preview(timestamptz) to service_role;
grant execute on function public.class_reminders_claim(timestamptz, integer) to service_role;

-- 5. Self-checks ---------------------------------------------------------------------------------
do $$
begin
  if to_regclass('private.class_reminder_sends_once_invited') is null
     or exists (select 1 from private.class_reminder_sends where num_nonnulls(user_id, application_id, invited_email) <> 1) then
    raise exception 'self-check: send log';
  end if;
  if pg_get_function_result('public.class_reminders_claim(timestamptz,integer)'::regprocedure) not like '%invited boolean%'
     or pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) not like '%(''2h'', 100, 0)%'
     or pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) not like '%admins as (%' then
    raise exception 'self-check: functions';
  end if;
  if has_table_privilege('authenticated', 'private.class_reminder_sends', 'select')
     or has_function_privilege('anon', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.class_reminders_preview(timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'private.class_reminders_due(timestamptz)', 'execute')
     or not has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or not has_function_privilege('service_role', 'public.class_reminders_preview(timestamptz)', 'execute') then
    raise exception 'self-check: privileges';
  end if;
end $$;

commit;
