-- =============================================================================
-- ROLLBACK of 20261204002700 — class reminders for applicants
-- =============================================================================
-- Restores the 20261201002600 versions of private.class_reminders_due and public.class_reminders_claim
-- (registered students only) and removes the application column from the send log. The log rows of reminders
-- already sent to applicants are deleted (students' rows are kept). Deploy the class-reminders Edge Function of
-- the same release afterwards (it works with either version: a missing "applicant" column counts as false).
-- =============================================================================

begin;

delete from private.class_reminder_sends where application_id is not null;
drop index if exists private.class_reminder_sends_once_application;
alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_one_recipient;
alter table private.class_reminder_sends alter column user_id set not null;
alter table private.class_reminder_sends drop column if exists application_id;

drop function if exists private.class_reminders_due(timestamptz);
create function private.class_reminders_due(p_now timestamptz)
returns table (event_id bigint, class_start_at timestamptz, class_end_at timestamptz, title text, location text,
               kind text, user_id uuid)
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
    select r.user_id, coalesce(r.learning_mode, 'offline') as learning_mode
      from public.student_registrations r
      join auth.users u on u.id = r.user_id
     where u.email is not null and u.email_confirmed_at is not null and u.deleted_at is null
       and not exists (select 1 from public.student_suspensions s where s.user_id = r.user_id)
       and not exists (select 1 from private.admin_users a where a.user_id = r.user_id)
  )
  select c.id, c.start_at, c.end_at, c.title, c.location, c.kind, s.user_id
    from classes c
    join students s on (c.learning_mode is null or s.learning_mode = c.learning_mode)
   where not exists (select 1 from private.class_reminder_sends x
                      where x.event_id = c.id and x.class_start_at = c.start_at and x.kind = c.kind and x.user_id = s.user_id);
$$;
comment on function private.class_reminders_due(timestamptz) is
  'Reminders due at p_now and not yet recorded: (class, class time, kind 48h/24h/2h, student).';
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

drop function if exists public.class_reminders_claim(timestamptz, integer);
create function public.class_reminders_claim(p_now timestamptz default null, p_limit integer default 900)
returns table (send_id bigint, kind text, email text, full_name text, title text, class_start_at timestamptz,
               class_end_at timestamptz, location text)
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
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id)
    select d.event_id, d.class_start_at, d.kind, d.user_id
      from private.class_reminders_due(v_now) d
     order by d.class_start_at, d.kind, d.user_id
     limit p_limit
    on conflict on constraint class_reminder_sends_once do nothing
    returning id
  )
  select coalesce(array_agg(z.id), '{}') into v_ids
    from (select id from retry union all select id from fresh) z;

  return query
  select x.id, x.kind, u.email::text, p.full_name, e.title, e.start_at, e.end_at, e.location
    from private.class_reminder_sends x
    join public.cohort_events e on e.id = x.event_id
    join auth.users u on u.id = x.user_id
    left join public.profiles p on p.id = x.user_id
   where x.id = any (v_ids)
   order by x.id;
end;
$$;
comment on function public.class_reminders_claim(timestamptz, integer) is
  'Edge Function only: records due reminders as sending and returns them (with the address to send to).';

revoke all on function public.class_reminders_preview(timestamptz) from public, anon, authenticated;
revoke all on function public.class_reminders_claim(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.class_reminders_preview(timestamptz) to service_role;
grant execute on function public.class_reminders_claim(timestamptz, integer) to service_role;

commit;
