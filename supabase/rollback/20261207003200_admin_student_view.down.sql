-- =============================================================================
-- ROLLBACK of 20261207003200 — admin student view
-- =============================================================================
-- Restores the definitions live before 20261207003200: private.is_registered (registered students only), the four
-- read rules (registered students only) and the three admin statistics functions (all attempts counted).
-- Admins' own lesson progress and quiz attempts made in student view are KEPT (no data is deleted); they simply
-- cannot add more, and those attempts count in the quiz statistics again.
-- =============================================================================

begin;

create or replace function private.is_registered(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and exists (select 1 from public.student_registrations r where r.user_id = p_user);
$$;
comment on function private.is_registered(uuid) is null;
revoke all on function private.is_registered(uuid) from public, anon, authenticated;

drop policy if exists "Registered students can read course subtopics" on public.course_subtopics;
create policy "Registered students can read course subtopics"
  on public.course_subtopics for select to authenticated
  using (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid())));

drop policy if exists "Registered students can read quiz questions" on public.quiz_questions;
create policy "Registered students can read quiz questions"
  on public.quiz_questions for select to authenticated
  using (exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid())));

drop policy if exists "Registered students can read published cohort events" on public.cohort_events;
create policy "Registered students can read published cohort events"
  on public.cohort_events for select to authenticated
  using (is_published
         and (learning_mode is null or learning_mode = 'offline')
         and exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid())));

drop policy if exists "Registered students can read live announcements" on public.announcements;
create policy "Registered students can read live announcements"
  on public.announcements for select to authenticated
  using (is_published
         and starts_at <= now()
         and (ends_at is null or ends_at > now())
         and exists (select 1 from public.student_registrations r where r.user_id = (select auth.uid()))
         and not public.am_i_suspended());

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
  select d.quiz_id, d.module_id,
         (select s.title from public.course_subtopics s where s.quiz_id = d.quiz_id order by s.module_id, s.position limit 1),
         d.pass_mark,
         (select count(distinct qa.user_id)::integer from public.quiz_attempts qa where qa.quiz_id = d.quiz_id),
         (select count(*)::integer from public.quiz_attempts qa where qa.quiz_id = d.quiz_id),
         (select round(avg(qa.percentage))::integer from public.quiz_attempts qa where qa.quiz_id = d.quiz_id),
         (select round(avg(b.best))::integer from (select max(qa.percentage) as best from public.quiz_attempts qa
                                                    where qa.quiz_id = d.quiz_id group by qa.user_id) b),
         (select count(*)::integer from (select distinct qa.user_id from public.quiz_attempts qa where qa.quiz_id = d.quiz_id) u
           where private.quiz_passed(u.user_id, d.quiz_id)),
         (select count(*)::integer from private.quiz_answer_keys k where k.quiz_id = d.quiz_id),
         d.max_attempts,
         (select count(*)::integer from (select distinct qa.user_id from public.quiz_attempts qa where qa.quiz_id = d.quiz_id) u
           where exists (select 1 from private.quiz_state(u.user_id, d.quiz_id) st where st.locked))
    from private.quiz_definitions d
   where exists (select 1 from public.course_subtopics s where s.quiz_id = d.quiz_id)
   order by d.module_id,
            (select min(s.position) from public.course_subtopics s where s.quiz_id = d.quiz_id);
end;
$$;
comment on function public.admin_quiz_summary() is null;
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
    left join public.quiz_attempts qa on qa.quiz_id = k.quiz_id
   where k.quiz_id = p_quiz_id
   group by k.question_id, q.position, q.prompt, k.correct_option
   order by q.position nulls last, k.question_id;
end;
$$;
comment on function public.admin_quiz_question_stats(text) is null;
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
    'quiz_attempts_7d',  (select count(*) from public.quiz_attempts qa where qa.submitted_at >= now() - interval '7 days'),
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

do $$
begin
  if pg_get_functiondef('private.is_registered(uuid)'::regprocedure) ~ 'is_admin'
     or exists (select 1 from pg_policies where schemaname = 'public' and qual ~ 'am_i_admin'
                  and policyname in ('Registered students can read course subtopics', 'Registered students can read quiz questions',
                                     'Registered students can read published cohort events', 'Registered students can read live announcements')) then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
