-- =============================================================================
-- ROLLBACK of 20261204003000 — allowed emails that have not registered no longer get class reminders.
-- Restores the 20261204002900 functions (students, admins, pending / approved applications; same-day reminder at
-- 2:45 PM) and removes the invited_email column. Log rows of reminders already sent to allowed emails are deleted.
-- Deploy the Edge Function of commit 68f7e0b afterwards (or keep the newer one: a missing "invited" column is false).
-- =============================================================================

begin;

delete from private.class_reminder_sends where invited_email is not null;
drop index if exists private.class_reminder_sends_once_invited;
alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_one_recipient;
alter table private.class_reminder_sends drop column if exists invited_email;
alter table private.class_reminder_sends
  add constraint class_reminder_sends_one_recipient check (num_nonnulls(user_id, application_id) = 1);

drop function if exists public.class_reminders_claim(timestamptz, integer);
drop function if exists private.class_reminders_due(timestamptz);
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
  admins as (
    -- 20261204002900: admins get every class reminder (learning_mode null = classes of any mode)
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
  recipients as (
    select s.user_id, null::bigint as application_id, s.email, s.learning_mode from students s
    union all
    select ad.user_id, null::bigint, ad.email, ad.learning_mode from admins ad
    union all
    select null::uuid, ap.application_id, ap.email, ap.learning_mode from applicants ap
  )
  select c.id, c.start_at, c.end_at, c.title, c.location, c.kind, r.user_id, r.application_id
    from classes c
    join recipients r on (c.learning_mode is null or r.learning_mode is null or r.learning_mode = c.learning_mode)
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
  'Reminders due at p_now and not yet recorded: (class, class time, kind 48h/24h/2h, student / admin OR application). Windows: 48h 48 h–24 h, 24h 24 h–1 h 55 min, 2h (same day) 1 h 55 min–start.';
revoke all on function private.class_reminders_due(timestamptz) from public, anon, authenticated;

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
revoke all on function public.class_reminders_preview(timestamptz) from public, anon, authenticated;
grant execute on function public.class_reminders_preview(timestamptz) to service_role;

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

commit;
