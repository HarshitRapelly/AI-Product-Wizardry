-- =============================================================================
-- ROLLBACK of 20261204002900 — admins no longer get class reminders: restores the 20261204002800 version of
-- private.class_reminders_due (students + pending / approved applicants; same-day reminder at 2:45 PM).
-- Already-sent admin reminders stay in the log. To bring back the admin summary, deploy the Edge Function of
-- commit 2750b68 and set REMINDER_ADMIN_TO.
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

commit;
