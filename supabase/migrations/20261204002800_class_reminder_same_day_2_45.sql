-- =============================================================================
-- 20261204002800 — Same-day class reminder at 2:45 PM (1 h 55 min before a 4:40 PM class)
-- =============================================================================
-- Run AFTER 20261204002700. Single transaction; re-runnable.
--
-- WHAT IT CHANGES: the reminder windows are now in minutes —
--   48h: from 48 h to 24 h before the start          (unchanged)
--   24h: from 24 h to 1 h 55 min before              (was: to 2 h before)
--   2h:  from 1 h 55 min before until the start      (was: from 2 h before) → 2:45 PM IST for a 4:40 PM class
--   The job runs every 5 minutes (… 2:40, 2:45 …), so the same-day reminder goes out at 2:45 PM sharp.
--   private.class_reminders_due and public.class_reminders_claim (its retry window) get the new windows;
--   everything else is exactly as in 20261204002700 (students + pending / approved applicants, once each).
--   The kind name '2h' is kept (it is stored in the send log).
--
-- ROLLBACK: supabase/rollback/20261204002800_class_reminder_same_day_2_45.down.sql (restores the 20261204002700 windows)
-- VERIFY:   supabase/tests/20261204002800_class_reminder_same_day_2_45_readonly_verification.sql
-- TESTS:    supabase/tests/class_reminders_checks.sql (boundaries at 1 h 55 min), class_reminders_applicants_checks.sql
-- =============================================================================

begin;

create or replace function private.class_reminders_due(p_now timestamptz)
returns table (event_id bigint, class_start_at timestamptz, class_end_at timestamptz, title text, location text,
               kind text, user_id uuid, application_id bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with k (kind, hi, lo) as (values ('48h', 2880, 1440), ('24h', 1440, 115), ('2h', 115, 0)),   -- minutes before the start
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
  recipients as (
    select s.user_id, null::bigint as application_id, s.email, s.learning_mode from students s
    union all
    select null::uuid, ap.application_id, ap.email, ap.learning_mode from applicants ap
  )
  select c.id, c.start_at, c.end_at, c.title, c.location, c.kind, r.user_id, r.application_id
    from classes c
    join recipients r on (c.learning_mode is null or r.learning_mode = c.learning_mode)
   where not exists (
     select 1
       from private.class_reminder_sends x
       left join auth.users xu on xu.id = x.user_id
       left join private.registration_applications xa on xa.id = x.application_id
      where x.event_id = c.id and x.class_start_at = c.start_at and x.kind = c.kind
        and (x.user_id = r.user_id or x.application_id = r.application_id
             or lower(xu.email) = r.email or xa.email = r.email));
$$;
comment on function private.class_reminders_due(timestamptz) is
  'Reminders due at p_now and not yet recorded: (class, class time, kind 48h/24h/2h, student OR application). Windows: 48h 48 h–24 h, 24h 24 h–1 h 55 min, 2h (same day) 1 h 55 min–start.';
revoke all on function private.class_reminders_due(timestamptz) from public, anon, authenticated;

create or replace function public.class_reminders_claim(p_now timestamptz default null, p_limit integer default 900)
returns table (send_id bigint, kind text, email text, full_name text, title text, class_start_at timestamptz,
               class_end_at timestamptz, location text, applicant boolean)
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
                     join (values ('48h', 2880, 1440), ('24h', 1440, 115), ('2h', 115, 0)) k (kind, hi, lo) on k.kind = x.kind
                    where e.id = x.event_id and e.start_at = x.class_start_at and e.is_published
                      and e.start_at - make_interval(mins => k.hi) <= v_now
                      and v_now < e.start_at - make_interval(mins => k.lo))
    returning x.id
  ), fresh as (
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id, application_id)
    select d.event_id, d.class_start_at, d.kind, d.user_id, d.application_id
      from private.class_reminders_due(v_now) d
     order by d.class_start_at, d.kind, d.user_id nulls last, d.application_id
     limit p_limit
    on conflict do nothing
    returning id
  )
  select coalesce(array_agg(z.id), '{}') into v_ids
    from (select id from retry union all select id from fresh) z;

  return query
  select x.id, x.kind,
         case when x.application_id is null then u.email::text else a.email end,
         case when x.application_id is null then p.full_name else a.full_name end,
         e.title, e.start_at, e.end_at, e.location,
         x.application_id is not null
    from private.class_reminder_sends x
    join public.cohort_events e on e.id = x.event_id
    left join auth.users u on u.id = x.user_id
    left join public.profiles p on p.id = x.user_id
    left join private.registration_applications a on a.id = x.application_id
   where x.id = any (v_ids)
   order by x.id;
end;
$$;

revoke all on function public.class_reminders_claim(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.class_reminders_claim(timestamptz, integer) to service_role;

-- Self-checks: a 4:40 PM class gets its same-day reminder from 2:45 PM and the 1-day reminder until 2:45 PM
do $$
declare t timestamptz := '2096-01-01 16:40+05:30';
begin
  if pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) not like '%(''2h'', 115, 0)%'
     or pg_get_functiondef('public.class_reminders_claim(timestamptz,integer)'::regprocedure) not like '%(''2h'', 115, 0)%' then
    raise exception 'self-check: new windows';
  end if;
  if to_char((t - make_interval(mins => 115)) at time zone 'Asia/Kolkata', 'HH24:MI') <> '14:45' then
    raise exception 'self-check: same-day reminder time';
  end if;
  if has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or not has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute') then
    raise exception 'self-check: privileges';
  end if;
end $$;

commit;
