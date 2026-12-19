-- =============================================================================
-- 20261219006800 — Class attendance, synced from the team's Google Sheet
-- =============================================================================
-- Run AFTER 20261219006700. Single transaction; re-runnable. Changes no existing table or function.
--
-- The programme team marks attendance in the Google Sheet "AI Product Wizardry_Offline Batch 1" (tab Attendance:
-- row 1 = session code, row 2 = class date, then one row per student with the college roll number in "Student Id"
-- and Present / Absent per class). A script in the sheet (scripts/attendance/AttendanceSync.gs) sends the whole grid
-- to the Edge Function "attendance-sync" (button + nightly), which calls public.attendance_sync(). The sheet stays
-- the master copy: every sync re-sends everything, so a corrected mark is corrected here on the next sync.
--
--   private.attendance_classes      one row per class date (session code from the sheet)
--   private.class_attendance        one row per student per class: present true / false
--   private.attendance_syncs        one row per sync: counts + what could not be used (roll numbers only)
--   public.attendance_sync(jsonb)   service_role only (Edge Function): validates and saves a sync, returns a report
--   public.my_attendance()          a student: their OWN classes and marks only
--   public.admin_attendance()       admins: every offline student's marks, the classes and the last syncs
--
-- Rules of a sync:
--   - a class (sheet column) is used only when its date is today or earlier (IST) AND at least one student is marked
--     Present in it, so a column pre-filled with "Absent" is never taken as real; skipped columns are reported;
--   - students are matched by college roll number (student_registrations.college_id_number, case and spaces
--     ignored), offline students only, never admins; a roll number that matches nobody, matches more than one
--     student, or appears twice in the sheet is reported and not used (nothing is guessed);
--   - a cell other than Present / Absent (e.g. empty) is not recorded; marks are only added or changed, never deleted.
--
-- ROLLBACK: supabase/rollback/20261219006800_class_attendance.down.sql
-- VERIFY:   supabase/tests/20261219006800_class_attendance_readonly_verification.sql
-- TESTS:    supabase/tests/attendance_checks.sql
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'student_registrations'
                  and column_name = 'college_id_number') then
    raise exception 'PRE-CHECK FAILED: 20261118120012 (college_id_number) must be applied first';
  end if;
  if to_regprocedure('private.require_admin()') is null or to_regprocedure('private.is_admin(uuid)') is null then
    raise exception 'PRE-CHECK FAILED: the admin helpers (20261124001000) must be applied first';
  end if;
end $$;

-- 1. Tables ---------------------------------------------------------------------------------------------------------
create table if not exists private.attendance_classes (
  class_date    date        primary key check (class_date between date '2026-11-01' and date '2027-12-31'),
  session_code  text        not null check (char_length(btrim(session_code)) between 1 and 80),
  first_synced  timestamptz not null default now(),
  last_synced   timestamptz not null default now()
);
comment on table private.attendance_classes is 'One row per class date taken from the attendance sheet (20261219006800).';

create table if not exists private.class_attendance (
  user_id      uuid        not null references auth.users (id) on delete cascade,
  class_date   date        not null references private.attendance_classes (class_date) on delete cascade,
  present      boolean     not null,
  updated_at   timestamptz not null default now(),
  primary key (user_id, class_date)
);
comment on table private.class_attendance is 'Present / absent per student per class, synced from the attendance sheet (20261219006800).';

create table if not exists private.attendance_syncs (
  id           bigint      generated always as identity primary key,
  synced_at    timestamptz not null default now(),
  trigger_kind text        not null check (trigger_kind in ('button', 'nightly', 'test')),
  classes_used int         not null,
  marks_saved  int         not null,
  marks_changed int        not null,
  report       jsonb       not null default '{}'::jsonb
);
comment on table private.attendance_syncs is 'One row per attendance sync: counts and what could not be used (roll numbers and column dates only).';

-- A date string → date, or null when it is not a real date (e.g. 2026-02-30).
create or replace function private.attendance_try_date(p text)
returns date
language plpgsql
immutable
set search_path = ''
as $$
begin
  return p::date;
exception when others then
  return null;
end;
$$;
revoke all on function private.attendance_try_date(text) from public, anon, authenticated;

-- 2. The sync (service_role only) -----------------------------------------------------------------------------------
-- p_payload: {"trigger": "button" | "nightly" | "test",
--             "classes": [{"date": "2026-11-30", "code": "M1_T1_ST1&2"}, ...],
--             "rows":    [{"roll": "N24H01A0378", "marks": {"2026-11-30": "Present", ...}}, ...]}
create or replace function public.attendance_sync(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_today    date := (now() at time zone 'Asia/Kolkata')::date;
  v_trigger  text := coalesce(p_payload ->> 'trigger', 'button');
  v_saved    int := 0;
  v_changed  int := 0;
  v_used     int := 0;
  v_report   jsonb;
begin
  if p_payload is null or jsonb_typeof(p_payload -> 'classes') <> 'array' or jsonb_typeof(p_payload -> 'rows') <> 'array' then
    raise exception 'invalid_payload: classes and rows must be arrays' using errcode = '22023';
  end if;
  if v_trigger not in ('button', 'nightly', 'test') then v_trigger := 'button'; end if;
  if jsonb_array_length(p_payload -> 'classes') > 300 or jsonb_array_length(p_payload -> 'rows') > 2000 then
    raise exception 'invalid_payload: too many classes or rows' using errcode = '22023';
  end if;

  drop table if exists aiw_att_cls, aiw_att_rows, aiw_att_match, aiw_att_use;

  -- Classes sent by the sheet (a date that is not a valid date in the programme's range is reported, not used).
  create temporary table aiw_att_cls on commit drop as
  select date_text, code,
         case when date_text ~ '^\d{4}-\d{2}-\d{2}$' and private.attendance_try_date(date_text) between date '2026-11-01' and date '2027-12-31'
              then private.attendance_try_date(date_text) end as d
    from (select btrim(coalesce(c ->> 'date', '')) as date_text, left(btrim(coalesce(c ->> 'code', '')), 80) as code
            from jsonb_array_elements(p_payload -> 'classes') c) x;

  -- Rows: roll number normalised (upper case, no spaces); marks per class date.
  create temporary table aiw_att_rows on commit drop as
  select upper(regexp_replace(coalesce(r ->> 'roll', ''), '\s', '', 'g')) as roll, r -> 'marks' as marks, ord
    from jsonb_array_elements(p_payload -> 'rows') with ordinality as x(r, ord);
  delete from aiw_att_rows where roll = '';

  -- Matching: offline students, not admins, by roll number.
  create temporary table aiw_att_match on commit drop as
  select ar.roll, ar.marks,
         (select count(*) from aiw_att_rows a2 where a2.roll = ar.roll) as times_in_sheet,
         (select count(*) from public.student_registrations sr
           where upper(regexp_replace(coalesce(sr.college_id_number, ''), '\s', '', 'g')) = ar.roll
             and sr.learning_mode = 'offline' and not private.is_admin(sr.user_id)) as matches,
         (select sr.user_id from public.student_registrations sr
           where upper(regexp_replace(coalesce(sr.college_id_number, ''), '\s', '', 'g')) = ar.roll
             and sr.learning_mode = 'offline' and not private.is_admin(sr.user_id) limit 1) as user_id
    from aiw_att_rows ar;

  -- Which classes are usable: valid date, not in the future, at least one Present among the sheet's rows.
  create temporary table aiw_att_use on commit drop as
  select c.d, max(c.code) as code
    from aiw_att_cls c
   where c.d is not null and c.d <= v_today
     and exists (select 1 from aiw_att_rows r where lower(btrim(r.marks ->> c.date_text)) = 'present')
   group by c.d;
  select count(*) into v_used from aiw_att_use;

  insert into private.attendance_classes (class_date, session_code)
  select d, coalesce(nullif(code, ''), to_char(d, 'Mon DD')) from aiw_att_use
  on conflict (class_date) do update set session_code = excluded.session_code, last_synced = now();

  -- Marks: only matched, unique rows; only Present / Absent cells.
  with m as (
    select mt.user_id, u.d, lower(btrim(mt.marks ->> to_char(u.d, 'YYYY-MM-DD'))) = 'present' as present
      from aiw_att_match mt
      join aiw_att_use u on lower(btrim(mt.marks ->> to_char(u.d, 'YYYY-MM-DD'))) in ('present', 'absent')
     where mt.matches = 1 and mt.times_in_sheet = 1
  ), up as (
    insert into private.class_attendance (user_id, class_date, present)
    select user_id, d, present from m
    on conflict (user_id, class_date) do update set present = excluded.present, updated_at = now()
      where private.class_attendance.present is distinct from excluded.present
    returning 1
  )
  select (select count(*) from m), (select count(*) from up) into v_saved, v_changed;
  -- (v_changed counts new marks and changed marks; unchanged marks are not rewritten.)

  v_report := jsonb_build_object(
    'classes_used', (select coalesce(jsonb_agg(to_char(d, 'YYYY-MM-DD') order by d), '[]'::jsonb) from aiw_att_use),
    'classes_skipped_future', (select coalesce(jsonb_agg(date_text order by d), '[]'::jsonb) from aiw_att_cls where d > v_today),
    'classes_skipped_not_taken', (select coalesce(jsonb_agg(date_text order by d), '[]'::jsonb) from aiw_att_cls c
                                    where c.d <= v_today and not exists (select 1 from aiw_att_use u where u.d = c.d)),
    'classes_bad_date', (select coalesce(jsonb_agg(date_text), '[]'::jsonb) from aiw_att_cls where d is null),
    'students_matched', (select count(*) from aiw_att_match where matches = 1 and times_in_sheet = 1),
    'rolls_not_found', (select coalesce(jsonb_agg(distinct roll), '[]'::jsonb) from aiw_att_match where matches = 0),
    'rolls_ambiguous', (select coalesce(jsonb_agg(distinct roll), '[]'::jsonb) from aiw_att_match where matches > 1),
    'rolls_duplicated_in_sheet', (select coalesce(jsonb_agg(distinct roll), '[]'::jsonb) from aiw_att_match where times_in_sheet > 1),
    'offline_students_not_in_sheet', (select count(*) from public.student_registrations sr
                                        where sr.learning_mode = 'offline' and not private.is_admin(sr.user_id)
                                          and not exists (select 1 from aiw_att_match mt where mt.user_id = sr.user_id)),
    'marks_saved', v_saved,
    'marks_new_or_changed', v_changed);

  insert into private.attendance_syncs (trigger_kind, classes_used, marks_saved, marks_changed, report)
  values (v_trigger, v_used, v_saved, v_changed, v_report);

  return v_report;
end;
$$;
comment on function public.attendance_sync(jsonb) is
  'service_role (Edge Function attendance-sync): saves the attendance sheet grid; returns a report (20261219006800).';
revoke all on function public.attendance_sync(jsonb) from public, anon, authenticated;
grant execute on function public.attendance_sync(jsonb) to service_role;

-- 3. A student's own attendance ------------------------------------------------------------------------------------
create or replace function public.my_attendance()
returns table (class_date date, session_code text, present boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select c.class_date, c.session_code, a.present
    from private.attendance_classes c
    join private.class_attendance a on a.class_date = c.class_date and a.user_id = (select auth.uid())
   order by c.class_date;
$$;
comment on function public.my_attendance() is 'The signed-in student''s own attendance, one row per class (20261219006800).';
revoke all on function public.my_attendance() from public, anon, authenticated;
grant execute on function public.my_attendance() to authenticated;

-- 4. Admins: everyone ----------------------------------------------------------------------------------------------
create or replace function public.admin_attendance()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return jsonb_build_object(
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('date', c.class_date, 'code', c.session_code) order by c.class_date), '[]'::jsonb)
                  from private.attendance_classes c),
    'students', (select coalesce(jsonb_agg(jsonb_build_object(
                     'user_id', sr.user_id, 'full_name', p.full_name, 'student_code', sr.student_code,
                     'roll', sr.college_id_number,
                     'suspended', exists (select 1 from public.student_suspensions s where s.user_id = sr.user_id),
                     'marks', (select coalesce(jsonb_object_agg(a.class_date, a.present), '{}'::jsonb)
                                 from private.class_attendance a where a.user_id = sr.user_id))
                     order by lower(p.full_name)), '[]'::jsonb)
                   from public.student_registrations sr
                   join public.profiles p on p.id = sr.user_id
                  where sr.learning_mode = 'offline' and not private.is_admin(sr.user_id)),
    'syncs', (select coalesce(jsonb_agg(jsonb_build_object('at', s.synced_at, 'trigger', s.trigger_kind, 'classes_used', s.classes_used,
                                                           'marks_saved', s.marks_saved, 'marks_changed', s.marks_changed,
                                                           'report', s.report) order by s.synced_at desc), '[]'::jsonb)
                from (select * from private.attendance_syncs order by synced_at desc limit 5) s));
end;
$$;
comment on function public.admin_attendance() is 'Admins: every offline student''s attendance, the classes and the last 5 syncs (20261219006800).';
revoke all on function public.admin_attendance() from public, anon, authenticated;
grant execute on function public.admin_attendance() to authenticated;

-- 5. Self-checks ---------------------------------------------------------------------------------------------------
do $$
begin
  if has_function_privilege('authenticated', 'public.attendance_sync(jsonb)', 'execute')
     or has_function_privilege('anon', 'public.attendance_sync(jsonb)', 'execute')
     or not has_function_privilege('service_role', 'public.attendance_sync(jsonb)', 'execute')
     or has_function_privilege('anon', 'public.my_attendance()', 'execute')
     or has_function_privilege('anon', 'public.admin_attendance()', 'execute') then
    raise exception 'SELF-CHECK FAILED: function privileges';
  end if;
  if has_table_privilege('authenticated', 'private.class_attendance', 'select')
     or has_table_privilege('anon', 'private.class_attendance', 'select') then
    raise exception 'SELF-CHECK FAILED: attendance table readable directly';
  end if;
end $$;

commit;
