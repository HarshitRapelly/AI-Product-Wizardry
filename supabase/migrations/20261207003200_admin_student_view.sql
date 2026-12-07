-- =============================================================================
-- 20261207003200 — Admins can use the student portal ("student view") with their own account
-- =============================================================================
-- Run AFTER 20261125001300 (quiz rules), 20261201002500 (lesson locks). Single transaction; re-runnable.
--
-- WHY (requested 7 Dec 2026): the admin accounts (private.admin_users) also get a student side — lessons,
-- quizzes, calendar, announcements, news and their own progress — which they switch to from the admin portal's
-- sidebar (and back). They still have NO student registration and NO Student ID (numbering stays for students
-- only), cannot create a cohort profile (so they never appear to students as classmates), and stay out of every
-- student list and statistic.
--
-- WHAT CHANGES
--   1. private.is_registered(uid) = registered student OR admin ("may use the learning portal"). It gates: lesson
--      progress, quiz submission, quiz states and review, locked-lesson lists and the cohort directory. It is not
--      used for registration, Student IDs, class reminders or any admin list.
--   2. The read rules that required a registration also accept an admin (public.am_i_admin()):
--        course_subtopics, quiz_questions, cohort_events, announcements.
--      Every other rule applies to admins exactly as to students: module release, previous module complete, admin
--      lesson locks, Online locked, quiz attempt limits.
--   3. Admin statistics leave admins' own quiz attempts out: admin_quiz_summary, admin_quiz_question_stats and
--      admin_overview (quiz attempts in the last 7 days). Student lists, at-risk, cohort and CSV exports already
--      leave admins out (admin_list_students / admin_list_cohort).
--
-- NOT CHANGED: registration (admins still cannot register as students), Student IDs, class reminders, cohort
--   profiles (admins cannot create one), any data row.
--
-- ROLLBACK: supabase/rollback/20261207003200_admin_student_view.down.sql
-- VERIFY:   supabase/tests/20261207003200_admin_student_view_readonly_verification.sql
-- TESTS:    supabase/tests/admin_student_view_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.is_admin(uuid)') is null or to_regprocedure('public.am_i_admin()') is null then
    raise exception '20261124001000 (admin access) must be applied first';
  end if;
  if to_regprocedure('private.quiz_state(uuid,text)') is null or to_regprocedure('public.lesson_unlocked(text)') is null then
    raise exception '20261125001300 (quiz rules) and 20261201002500 (lesson locks) must be applied first';
  end if;
end $$;

-- 1. "May use the learning portal" ------------------------------------------------------------
create or replace function private.is_registered(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and (exists (select 1 from public.student_registrations r where r.user_id = p_user)
          or private.is_admin(p_user));
$$;
comment on function private.is_registered(uuid) is
  'May use the learning portal: a registered student, or an admin in student view (20261207003200). Admins still have no registration and no Student ID.';
revoke all on function private.is_registered(uuid) from public, anon, authenticated;

-- 2. Read rules: registered student OR admin ---------------------------------------------------
drop policy if exists "Registered students can read course subtopics" on public.course_subtopics;
create policy "Registered students can read course subtopics"
  on public.course_subtopics
  for select
  to authenticated
  using (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid()))
         or (select public.am_i_admin()));

drop policy if exists "Registered students can read quiz questions" on public.quiz_questions;
create policy "Registered students can read quiz questions"
  on public.quiz_questions
  for select
  to authenticated
  using (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid()))
         or (select public.am_i_admin()));

drop policy if exists "Registered students can read published cohort events" on public.cohort_events;
create policy "Registered students can read published cohort events"
  on public.cohort_events
  for select
  to authenticated
  using (is_published
         and (learning_mode is null or learning_mode = 'offline')
         and (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid()))
              or (select public.am_i_admin())));

drop policy if exists "Registered students can read live announcements" on public.announcements;
create policy "Registered students can read live announcements"
  on public.announcements
  for select
  to authenticated
  using (is_published
         and starts_at <= now()
         and (ends_at is null or ends_at > now())
         and (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid()))
              or (select public.am_i_admin()))
         and not public.am_i_suspended());

-- 3. Admin statistics without admins' own attempts --------------------------------------------
create or replace function public.admin_quiz_summary()
returns table (quiz_id text, module_id smallint, title text, pass_mark smallint, students integer, attempts integer,
               avg_pct integer, avg_best_pct integer, passed_students integer,
               questions integer, max_attempts smallint, locked_students integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return query
  with att as (
    select a.* from public.quiz_attempts a where not private.is_admin(a.user_id)
  )
  select d.quiz_id, d.module_id,
         (select s.title from public.course_subtopics s where s.quiz_id = d.quiz_id order by s.module_id, s.position limit 1),
         d.pass_mark,
         (select count(distinct x.user_id)::integer from att x where x.quiz_id = d.quiz_id),
         (select count(*)::integer from att x where x.quiz_id = d.quiz_id),
         (select round(avg(x.percentage))::integer from att x where x.quiz_id = d.quiz_id),
         (select round(avg(b.best))::integer from (select max(x.percentage) as best from att x
                                                    where x.quiz_id = d.quiz_id group by x.user_id) b),
         (select count(*)::integer from (select distinct x.user_id from att x where x.quiz_id = d.quiz_id) u
           where private.quiz_passed(u.user_id, d.quiz_id)),
         (select count(*)::integer from private.quiz_answer_keys k where k.quiz_id = d.quiz_id),
         d.max_attempts,
         (select count(*)::integer from (select distinct x.user_id from att x where x.quiz_id = d.quiz_id) u
           where exists (select 1 from private.quiz_state(u.user_id, d.quiz_id) st where st.locked))
    from private.quiz_definitions d
   where exists (select 1 from public.course_subtopics s where s.quiz_id = d.quiz_id)
   order by d.module_id,
            (select min(s.position) from public.course_subtopics s where s.quiz_id = d.quiz_id);
end;
$$;
comment on function public.admin_quiz_summary() is
  'Admins: per quiz — students, attempts, averages, passed / locked students, questions, rules. Admins'' own attempts (student view) are left out.';
revoke all on function public.admin_quiz_summary() from public, anon, authenticated;
grant execute on function public.admin_quiz_summary() to authenticated;

create or replace function public.admin_quiz_question_stats(p_quiz_id text)
returns table (question_id integer, question_position integer, prompt text, attempts integer, correct_pct integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return query
  select k.question_id::integer, q.position::integer, q.prompt,
         count(qa.id)::integer,
         case when count(qa.id) = 0 then null
              else round(100.0 * count(qa.id) filter (where (qa.answers ->> k.question_id::text)::integer = k.correct_option)
                         / count(qa.id))::integer end
    from private.quiz_answer_keys k
    left join public.quiz_questions q on q.quiz_id = k.quiz_id and q.question_id = k.question_id
    left join public.quiz_attempts qa on qa.quiz_id = k.quiz_id and not private.is_admin(qa.user_id)
   where k.quiz_id = p_quiz_id
   group by k.question_id, q.position, q.prompt, k.correct_option
   order by q.position nulls last, k.question_id;
end;
$$;
comment on function public.admin_quiz_question_stats(text) is
  'Admins: share of students'' attempts that answered each question correctly (admins'' own attempts left out).';
revoke all on function public.admin_quiz_question_stats(text) from public, anon, authenticated;
grant execute on function public.admin_quiz_question_stats(text) to authenticated;

create or replace function public.admin_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.require_admin();
  with s as (select * from public.admin_list_students())
  select jsonb_build_object(
    'registered',        (select count(*) from s where s.is_registered),
    'not_registered',    (select count(*) from s where not s.is_registered),
    'suspended',         (select count(*) from s where s.suspended),
    'active_7d',         (select count(*) from s where s.is_registered and s.last_active_at >= now() - interval '7 days'),
    'avg_progress_pct',  (select coalesce(round(avg(s.progress_pct), 1), 0) from s where s.is_registered and not s.suspended),
    'module0_complete',  (select count(*) from s where s.is_registered and s.items_total > 0 and s.modules_complete >= 1),
    'at_risk',           (select count(*) from s where s.at_risk),
    'quiz_attempts_7d',  (select count(*) from public.quiz_attempts qa
                           where qa.submitted_at >= now() - interval '7 days' and not private.is_admin(qa.user_id)),
    'enquiries_new',     (select count(*) from public.enquiries e where e.status = 'new'),
    'brochure_7d',       (select count(*) from public.brochure_download_user_details b where b.created_at >= now() - interval '7 days'),
    'brochure_total',    (select count(*) from public.brochure_download_user_details),
    'events_next_14d',   (select count(*) from public.cohort_events e where e.is_published and e.start_at >= now() and e.start_at < now() + interval '14 days'),
    'announcements_live',(select count(*) from public.announcements a where a.is_published and a.starts_at <= now() and (a.ends_at is null or a.ends_at > now())),
    'open_modules',      (select coalesce(jsonb_agg(r.module_id order by r.module_id), '[]'::jsonb) from public.curriculum_module_releases r
                           where r.released or (r.release_at is not null and r.release_at <= now()))
  ) into v;
  return v;
end;
$$;
revoke all on function public.admin_overview() from public, anon, authenticated;
grant execute on function public.admin_overview() to authenticated;

-- 4. Self-checks --------------------------------------------------------------------------------
do $$
begin
  if pg_get_functiondef('private.is_registered(uuid)'::regprocedure) !~ 'is_admin' then
    raise exception 'self-check: is_registered accepts admins';
  end if;
  if (select count(*) from pg_policies
       where schemaname = 'public'
         and policyname in ('Registered students can read course subtopics', 'Registered students can read quiz questions',
                            'Registered students can read published cohort events', 'Registered students can read live announcements')
         and qual ~ 'am_i_admin') <> 4 then
    raise exception 'self-check: the 4 read rules accept admins';
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'cohort_events'
                  and policyname = 'Registered students can read published cohort events' and qual ~ 'offline') then
    raise exception 'self-check: cohort events keep the Online lock';
  end if;
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'cohort_profiles' and coalesce(with_check, '') ~ 'am_i_admin') then
    raise exception 'self-check: admins must not be able to create a cohort profile';
  end if;
  if pg_get_functiondef('public.admin_quiz_summary()'::regprocedure) !~ 'is_admin'
     or pg_get_functiondef('public.admin_quiz_question_stats(text)'::regprocedure) !~ 'is_admin'
     or pg_get_functiondef('public.admin_overview()'::regprocedure) !~ 'is_admin\(qa\.user_id\)' then
    raise exception 'self-check: admin statistics leave admins out';
  end if;
  if has_function_privilege('anon', 'public.admin_quiz_summary()', 'execute')
     or has_function_privilege('authenticated', 'private.is_registered(uuid)', 'execute') then
    raise exception 'self-check: privileges';
  end if;
end $$;

commit;
