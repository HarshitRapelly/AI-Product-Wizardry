-- =============================================================================
-- 20261207003700 — Admins in the student view: every uploaded module is open
-- =============================================================================
-- Run AFTER 20261207003200 (admin student view) and 20261207003300 (per-student Open + lessons).
-- Single transaction; re-runnable.
--
-- WHY (requested 7 Dec 2026): an admin who switches to the student portal should see every module that has content,
--   unlocked, whatever is uploaded so far — to check the course as a whole, not as one student's journey.
--
-- WHAT CHANGES (only for accounts in private.admin_users; students keep every rule exactly as before)
--   private.module_open_for(user, module)    a module WITH CONTENT is open for an admin (release, schedule and
--                                             module locks do not apply). Read rules + write guards use it.
--   private.module_opened_for(user, module)  true for an admin: no previous-module requirement, lessons in any
--                                             order, a quiz before its reading (as with a per-student "Open").
--   private.lesson_locked_for(user, lesson)  false for an admin: lessons locked for everyone are visible to admins.
--   public.my_module_access()                reason 'open_for_you' for an admin's modules with content, so the
--                                             portal shows them open and lets the admin take lessons in any order.
--   Unchanged for admins: quiz attempt limits, "a lesson with a quiz is done once its quiz is passed", the Online lock.
--   Admin activity stays out of every student statistic (20261207003200).
--
-- ROLLBACK: supabase/rollback/20261207003700_admin_student_view_all_open.down.sql
-- VERIFY:   supabase/tests/20261207003700_admin_student_view_all_open_readonly_verification.sql
-- TESTS:    supabase/tests/admin_all_open_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.module_opened_for(uuid,smallint)') is null
     or to_regprocedure('private.lesson_locked_for(uuid,text)') is null then
    raise exception '20261207003300 (per-student Open + lessons) must be applied first';
  end if;
  if pg_get_functiondef('private.is_registered(uuid)'::regprocedure) !~ 'is_admin' then
    raise exception '20261207003200 (admin student view) must be applied first';
  end if;
end $$;

-- 1. Module access: an admin sees every module that has content ------------------------------
create or replace function private.module_open_for(p_uid uuid, p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.is_admin(p_uid) and private.module_has_content(p_module) then true   -- 20261207003700
    when p_uid is not null and exists (select 1 from public.student_suspensions x where x.user_id = p_uid) then false
    else coalesce(
      (select o.access = 'open' from public.module_access_overrides o where o.user_id = p_uid and o.module_id = p_module),
      (select r.released or (r.release_at is not null and r.release_at <= now())
         from public.curriculum_module_releases r where r.module_id = p_module),
      false)
  end;
$$;
comment on function private.module_open_for(uuid, smallint) is
  'The module access rule: an admin → open when the module has content (20261207003700); suspended → closed; per-student override wins; otherwise released or release_at passed.';
revoke all on function private.module_open_for(uuid, smallint) from public, anon, authenticated;

-- 2. Progress rules: an admin is treated like a student the module was opened for ------------
create or replace function private.module_opened_for(p_user uuid, p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and (private.is_admin(p_user)                                                       -- 20261207003700
          or exists (select 1 from public.module_access_overrides o
                      where o.user_id = p_user and o.module_id = p_module and o.access = 'open'));
$$;
comment on function private.module_opened_for(uuid, smallint) is
  'An admin opened this module for this student (module_access_overrides.access = open), or the user is an admin (20261207003700): progress rules do not apply to it for them.';
revoke all on function private.module_opened_for(uuid, smallint) from public, anon, authenticated;

-- 3. Lesson locks do not apply to admins -----------------------------------------------------
create or replace function private.lesson_locked_for(p_user uuid, p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not private.is_admin(p_user)                                                    -- 20261207003700
     and coalesce(
           (select a.access = 'locked' from private.student_lesson_access a
             where a.user_id = p_user and (a.lesson_id = p_lesson or p_lesson = a.lesson_id || '-reading')
             limit 1),
           private.lesson_locked(p_lesson));
$$;
comment on function private.lesson_locked_for(uuid, text) is
  'Is this lesson (or the lesson of this "<id>-reading" row) locked for this student? Their own choice wins, otherwise the lock for everyone. Never for an admin (20261207003700).';
revoke all on function private.lesson_locked_for(uuid, text) from public, anon, authenticated;

-- 4. The portal's module list: an admin's modules with content are "open for you" -------------
create or replace function public.my_module_access()
returns table (module_id smallint, is_open boolean, reason text, release_at timestamptz, has_content boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_susp boolean;
  v_admin boolean;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  v_susp := exists (select 1 from public.student_suspensions x where x.user_id = v_uid);
  v_admin := private.is_admin(v_uid);
  return query
  select r.module_id,
         private.module_open_for(v_uid, r.module_id),
         case
           when v_admin and private.module_has_content(r.module_id) then 'open_for_you'   -- 20261207003700
           when v_susp then 'suspended'
           when o.access = 'open' then 'open_for_you'
           when o.access = 'locked' then 'locked_for_you'
           when r.released then 'released'
           when r.release_at is not null and r.release_at <= now() then 'released'
           when r.release_at is not null then 'scheduled'
           else 'not_released'
         end,
         case when r.release_at > now() then r.release_at end,
         private.module_has_content(r.module_id)
    from public.curriculum_module_releases r
    left join public.module_access_overrides o on o.user_id = v_uid and o.module_id = r.module_id
   order by r.module_id;
end;
$$;
comment on function public.my_module_access() is
  'Per module (module_id 1 = "Module 0"): open for the caller?, why (suspended / open_for_you / locked_for_you / released / scheduled / not_released; an admin gets open_for_you for every module with content), scheduled time, has content.';
revoke all on function public.my_module_access() from public, anon, authenticated;
grant execute on function public.my_module_access() to authenticated;

-- 5. Self-checks -------------------------------------------------------------------------------
do $$
declare v_admin uuid; v_student uuid;
begin
  -- with no caller (server side) nothing changes: the global setting
  if exists (select 1 from public.curriculum_module_releases r
              where private.module_open_for(null, r.module_id) is distinct from (r.released or (r.release_at is not null and r.release_at <= now()))) then
    raise exception 'SELF-CHECK FAILED: server-side module access changed';
  end if;
  if private.module_opened_for(null, 1::smallint) or private.lesson_locked_for(null, 'x') is null then
    raise exception 'SELF-CHECK FAILED: null user';
  end if;
  -- an existing admin (if any): every module with content open, every lesson unlocked
  select a.user_id into v_admin from private.admin_users a limit 1;
  if v_admin is not null then
    if exists (select 1 from generate_series(1, 12) m(n)
                where private.module_has_content(m.n::smallint) and not private.module_open_for(v_admin, m.n::smallint))
       or exists (select 1 from public.course_subtopics s where private.lesson_locked_for(v_admin, s.id)) then
      raise exception 'SELF-CHECK FAILED: admin does not see every uploaded module and lesson';
    end if;
  end if;
  -- an existing student (if any) is unaffected: their access equals the rule without the admin branch
  select g.user_id into v_student from public.student_registrations g where not private.is_admin(g.user_id) limit 1;
  if v_student is not null and exists (
       select 1 from public.curriculum_module_releases r
        where private.module_open_for(v_student, r.module_id) is distinct from (
              case when exists (select 1 from public.student_suspensions x where x.user_id = v_student) then false
                   else coalesce((select o.access = 'open' from public.module_access_overrides o where o.user_id = v_student and o.module_id = r.module_id),
                                 r.released or (r.release_at is not null and r.release_at <= now()), false) end)) then
    raise exception 'SELF-CHECK FAILED: a student''s module access changed';
  end if;
  if has_function_privilege('authenticated', 'private.module_open_for(uuid,smallint)', 'execute')
     or has_function_privilege('authenticated', 'private.module_opened_for(uuid,smallint)', 'execute')
     or has_function_privilege('authenticated', 'private.lesson_locked_for(uuid,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.my_module_access()', 'execute')
     or has_function_privilege('anon', 'public.my_module_access()', 'execute') then
    raise exception 'SELF-CHECK FAILED: privileges';
  end if;
end $$;

commit;
