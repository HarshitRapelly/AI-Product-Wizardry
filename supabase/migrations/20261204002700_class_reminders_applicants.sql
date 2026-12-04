-- =============================================================================
-- 20261204002700 — Class reminders also go to people with a pending (or approved, not yet registered) application
-- =============================================================================
-- Run AFTER 20261201002600 (class reminders) and 20261130002300 (applications). Single transaction; re-runnable.
--
-- WHAT IT CHANGES
--   * private.class_reminder_sends: a reminder is now for a student (user_id) OR an application (application_id,
--     new column) — exactly one of the two. Each application gets each reminder once (new unique index).
--   * private.class_reminders_due: recipients are the registered students (unchanged rules) PLUS applications
--     that are pending or approved and whose email has not registered yet (so approving someone does not stop
--     their reminders before they register). Not: rejected applications; emails of admins or suspended accounts.
--     A person is never reminded twice for the same class and kind, even if they register in between (matched
--     by email across both kinds of rows).
--   * public.class_reminders_claim: also records and returns application reminders; new result column
--     "applicant" (true for an application) so the email can say why it was received.
--
-- NOT CHANGED: windows (48h / 24h / 2h), retries, finish, preview (now counts applicants too), the scheduler,
--   who counts as a student, every other table.
--
-- ROLLBACK: supabase/rollback/20261204002700_class_reminders_applicants.down.sql
-- VERIFY:   supabase/tests/20261204002700_class_reminders_applicants_readonly_verification.sql
-- TESTS:    supabase/tests/class_reminders_applicants_checks.sql (and class_reminders_checks.sql still passes)
-- =============================================================================

begin;

do $$
begin
  if to_regclass('private.class_reminder_sends') is null or to_regclass('private.registration_applications') is null then
    raise exception '20261201002600 and 20261130002300 must be applied before 20261204002700';
  end if;
end $$;

-- 1. Send log: a student OR an application ------------------------------------------------
alter table private.class_reminder_sends
  add column if not exists application_id bigint references private.registration_applications (id) on delete cascade;
alter table private.class_reminder_sends alter column user_id drop not null;
alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_one_recipient;
alter table private.class_reminder_sends
  add constraint class_reminder_sends_one_recipient check (num_nonnulls(user_id, application_id) = 1);
create unique index if not exists class_reminder_sends_once_application
  on private.class_reminder_sends (event_id, class_start_at, kind, application_id) where application_id is not null;
comment on column private.class_reminder_sends.application_id is
  'Set (instead of user_id) for a reminder sent to a person whose application is pending or approved and who has not registered yet.';

-- 2. Due reminders: students + applicants --------------------------------------------------
drop function if exists private.class_reminders_due(timestamptz);
create function private.class_reminders_due(p_now timestamptz)
returns table (event_id bigint, class_start_at timestamptz, class_end_at timestamptz, title text, location text,
               kind text, user_id uuid, application_id bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with k (kind, hi, lo) as (values ('48h', 48, 24), ('24h', 24, 2), ('2h', 2, 0)),
  classes as (
    select e.id, e.start_at, e.end_at, e.title, e.location, e.learning_mode, k.kind
      from public.cohort_events e
      join k on e.start_at - make_interval(hours => k.hi) <= p_now
            and p_now < e.start_at - make_interval(hours => k.lo)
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
     -- already recorded for this person, as a student or as an applicant (matched by email as well)
     select 1
       from private.class_reminder_sends x
       left join auth.users xu on xu.id = x.user_id
       left join private.registration_applications xa on xa.id = x.application_id
      where x.event_id = c.id and x.class_start_at = c.start_at and x.kind = c.kind
        and (x.user_id = r.user_id or x.application_id = r.application_id
             or lower(xu.email) = r.email or xa.email = r.email));
$$;
comment on function private.class_reminders_due(timestamptz) is
  'Reminders due at p_now and not yet recorded: (class, class time, kind 48h/24h/2h, student OR application).';
revoke all on function private.class_reminders_due(timestamptz) from public, anon, authenticated;

-- 3. Preview (same definition; recreated so it binds to the new due function) ---------------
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

-- 4. Claim: records and returns application reminders too (new column "applicant") ---------
drop function if exists public.class_reminders_claim(timestamptz, integer);
create function public.class_reminders_claim(p_now timestamptz default null, p_limit integer default 900)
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
                     join (values ('48h', 48, 24), ('24h', 24, 2), ('2h', 2, 0)) k (kind, hi, lo) on k.kind = x.kind
                    where e.id = x.event_id and e.start_at = x.class_start_at and e.is_published
                      and e.start_at - make_interval(hours => k.hi) <= v_now
                      and v_now < e.start_at - make_interval(hours => k.lo))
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
comment on function public.class_reminders_claim(timestamptz, integer) is
  'Edge Function only: records due reminders as sending and returns them (address, name, class; applicant = sent because of an application).';

revoke all on function public.class_reminders_preview(timestamptz) from public, anon, authenticated;
revoke all on function public.class_reminders_claim(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.class_reminders_preview(timestamptz) to service_role;
grant execute on function public.class_reminders_claim(timestamptz, integer) to service_role;

-- 5. Self-checks ---------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'private' and table_name = 'class_reminder_sends' and column_name = 'application_id')
     or not exists (select 1 from pg_constraint where conname = 'class_reminder_sends_one_recipient')
     or to_regclass('private.class_reminder_sends_once_application') is null then
    raise exception 'self-check: send log columns / constraints';
  end if;
  if exists (select 1 from private.class_reminder_sends where num_nonnulls(user_id, application_id) <> 1) then
    raise exception 'self-check: a reminder row without exactly one recipient';
  end if;
  if pg_get_function_result('public.class_reminders_claim(timestamptz,integer)'::regprocedure) not like '%applicant boolean%' then
    raise exception 'self-check: claim must return the applicant column';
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
