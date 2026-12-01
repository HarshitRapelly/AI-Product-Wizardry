-- =============================================================================
-- 20261201002600 — Class reminder emails: 2 days, 1 day and 2 hours before each class
-- =============================================================================
-- Run AFTER 20261201002400 (programme calendar). Single transaction; re-runnable.
--
-- WHAT IT DOES
--   1. Class times: the 41 classes of the programme calendar (seed_key programme:mN:start / programme:mN:end /
--      programme:class:NN) get 4:40 PM – 6:00 PM IST (were all-day). Only rows that are still all-day are
--      changed, so a time an admin set is kept. Admins can change any class in Calendar & sessions.
--   2. private.class_reminder_sends: one row per reminder email (student, class, class time, 48h/24h/2h, status,
--      Brevo message id). Unique per student + class + class time + kind: a reminder is never sent twice;
--      a class moved to a new time gets its own reminders. No API access.
--   3. Which reminders are due (private.class_reminders_due): published, timed classes (category live_session,
--      not all-day) whose reminder window is open — 48h: from 48 h to 24 h before the start; 24h: from 24 h to
--      2 h before; 2h: from 2 h before to the start. A reminder that was missed is not sent after its window.
--      Recipients: registered students of the class's mode (offline), confirmed email, not suspended, not admins.
--   4. For the Edge Function "class-reminders" only (role service_role; not callable by anon or students):
--        public.class_reminders_preview(now)  due reminders per class and kind (counts; no emails)
--        public.class_reminders_claim(now, n) records up to n due reminders as 'sending' and returns them
--                                             (+ failed ones to retry, at most 3 attempts, inside the window)
--        public.class_reminders_finish(json)  marks them 'sent' (Brevo message id) or 'failed' (error)
--   5. Scheduler: extensions pg_cron, pg_net, supabase_vault; job "class-reminders" every 5 minutes calls
--      private.class_reminders_kick(), which calls the Edge Function with the URL and the shared secret stored
--      in Vault (names class_reminders_url, class_reminders_secret). Until both secrets exist it does nothing.
--      The function itself sends nothing until its REMINDERS_MODE secret is 'live' (default: dry run).
--
-- NOT CHANGED: holidays, breaks, guest lectures, due dates and admin-created events; registrations; any
--   other table. The Online lock (0800) is untouched.
--
-- ROLLBACK: supabase/rollback/20261201002600_class_reminders.down.sql
-- VERIFY:   supabase/tests/20261201002600_class_reminders_readonly_verification.sql
-- TESTS:    supabase/tests/class_reminders_checks.sql
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from public.cohort_events where seed_key = 'programme:class:02') then
    raise exception '20261201002400 (programme calendar) must be applied before 20261201002600';
  end if;
end $$;

-- 1. Extensions (Supabase: available on every plan) --------------------------------------
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
create extension if not exists supabase_vault;

-- 2. Class times: 4:40 PM – 6:00 PM IST ---------------------------------------------------
update public.cohort_events e
   set start_at = ((e.start_at at time zone 'Asia/Kolkata')::date + time '16:40') at time zone 'Asia/Kolkata',
       end_at   = ((e.start_at at time zone 'Asia/Kolkata')::date + time '18:00') at time zone 'Asia/Kolkata',
       all_day  = false
 where e.seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$'
   and e.all_day;

-- 3. Send log ------------------------------------------------------------------------------
create table if not exists private.class_reminder_sends (
  id               bigint      generated always as identity primary key,
  event_id         bigint      not null references public.cohort_events (id) on delete cascade,
  class_start_at   timestamptz not null,
  kind             text        not null check (kind in ('48h', '24h', '2h')),
  user_id          uuid        not null references auth.users (id) on delete cascade,
  status           text        not null default 'sending' check (status in ('sending', 'sent', 'failed')),
  attempts         smallint    not null default 1 check (attempts between 1 and 3),
  brevo_message_id text        check (brevo_message_id is null or char_length(brevo_message_id) <= 200),
  error            text        check (error is null or char_length(error) <= 500),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint class_reminder_sends_once unique (event_id, class_start_at, kind, user_id)
);
comment on table private.class_reminder_sends is
  'One row per class reminder email (48h / 24h / 2h before a class). Written only by the class-reminders Edge Function through public.class_reminders_claim / _finish.';
create index if not exists class_reminder_sends_status_idx on private.class_reminder_sends (status) where status <> 'sent';
alter table private.class_reminder_sends enable row level security;
revoke all on table private.class_reminder_sends from public, anon, authenticated;

-- 4. Due reminders -------------------------------------------------------------------------
create or replace function private.class_reminders_due(p_now timestamptz)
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

-- 5. Functions for the Edge Function (service_role only) -----------------------------------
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
comment on function public.class_reminders_preview(timestamptz) is
  'Edge Function only: due class reminders per class and kind, with the number of recipients (no addresses).';

create or replace function public.class_reminders_claim(p_now timestamptz default null, p_limit integer default 900)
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

create or replace function public.class_reminders_finish(p_results jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  if p_results is null or jsonb_typeof(p_results) <> 'array' then
    raise exception 'invalid_results' using errcode = '22023';
  end if;
  update private.class_reminder_sends x
     set status = r.status,
         brevo_message_id = left(r.message_id, 200),
         error = left(r.error, 500),
         updated_at = now()
    from jsonb_to_recordset(p_results) as r (id bigint, status text, message_id text, error text)
   where x.id = r.id and x.status = 'sending' and r.status in ('sent', 'failed');
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
comment on function public.class_reminders_finish(jsonb) is
  'Edge Function only: [{id, status sent|failed, message_id, error}] → updates the reminder rows that are sending.';

revoke all on function public.class_reminders_preview(timestamptz) from public, anon, authenticated;
revoke all on function public.class_reminders_claim(timestamptz, integer) from public, anon, authenticated;
revoke all on function public.class_reminders_finish(jsonb) from public, anon, authenticated;
grant execute on function public.class_reminders_preview(timestamptz) to service_role;
grant execute on function public.class_reminders_claim(timestamptz, integer) to service_role;
grant execute on function public.class_reminders_finish(jsonb) to service_role;

-- 6. Scheduler -----------------------------------------------------------------------------
create or replace function private.class_reminders_kick()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url    text;
  v_secret text;
begin
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'class_reminders_url';
  select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'class_reminders_secret';
  if v_url is null or v_secret is null then
    return null;   -- not set up in this environment yet: nothing to do
  end if;
  return net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-reminder-secret', v_secret),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000);
end;
$$;
comment on function private.class_reminders_kick() is
  'Called every 5 minutes by pg_cron job class-reminders: calls the class-reminders Edge Function (URL and secret from Vault).';
revoke all on function private.class_reminders_kick() from public, anon, authenticated;

select cron.schedule('class-reminders', '*/5 * * * *', 'select private.class_reminders_kick()');

-- 7. Self-checks ---------------------------------------------------------------------------
do $$
begin
  if (select count(*) from public.cohort_events
       where seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$') <> 41 then
    raise exception 'self-check: expected the 41 programme classes';
  end if;
  if exists (select 1 from public.cohort_events
              where seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$' and all_day) then
    raise exception 'self-check: a programme class is still all-day';
  end if;
  if not (select relrowsecurity from pg_class where oid = 'private.class_reminder_sends'::regclass)
     or has_table_privilege('authenticated', 'private.class_reminder_sends', 'select')
     or has_table_privilege('anon', 'private.class_reminder_sends', 'select') then
    raise exception 'self-check: class_reminder_sends must not be reachable through the API';
  end if;
  if has_function_privilege('anon', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.class_reminders_preview(timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'public.class_reminders_finish(jsonb)', 'execute')
     or not has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute') then
    raise exception 'self-check: function privileges';
  end if;
  if not exists (select 1 from cron.job where jobname = 'class-reminders' and schedule = '*/5 * * * *' and active) then
    raise exception 'self-check: cron job class-reminders';
  end if;
end $$;

commit;
