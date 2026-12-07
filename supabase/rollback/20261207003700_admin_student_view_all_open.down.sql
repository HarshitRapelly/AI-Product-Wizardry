-- ROLLBACK of 20261207003700 — admins in the student view follow the student rules again
-- (definitions as in 20261124001000_admin_access.sql and 20261207003300_student_module_open_and_lessons.sql).
begin;

create or replace function private.module_open_for(p_uid uuid, p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_uid is not null and exists (select 1 from public.student_suspensions x where x.user_id = p_uid) then false
    else coalesce(
      (select o.access = 'open' from public.module_access_overrides o where o.user_id = p_uid and o.module_id = p_module),
      (select r.released or (r.release_at is not null and r.release_at <= now())
         from public.curriculum_module_releases r where r.module_id = p_module),
      false)
  end;
$$;
comment on function private.module_open_for(uuid, smallint) is
  'The module access rule: suspended → closed; per-student override wins; otherwise released or release_at passed.';
revoke all on function private.module_open_for(uuid, smallint) from public, anon, authenticated;

create or replace function private.module_opened_for(p_user uuid, p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and exists (select 1 from public.module_access_overrides o
                  where o.user_id = p_user and o.module_id = p_module and o.access = 'open');
$$;
comment on function private.module_opened_for(uuid, smallint) is
  'An admin opened this module for this student (module_access_overrides.access = open): progress rules do not apply to it for them.';
revoke all on function private.module_opened_for(uuid, smallint) from public, anon, authenticated;

create or replace function private.lesson_locked_for(p_user uuid, p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select a.access = 'locked' from private.student_lesson_access a
      where a.user_id = p_user and (a.lesson_id = p_lesson or p_lesson = a.lesson_id || '-reading')
      limit 1),
    private.lesson_locked(p_lesson));
$$;
comment on function private.lesson_locked_for(uuid, text) is
  'Is this lesson (or the lesson of this "<id>-reading" row) locked for this student? Their own choice wins, otherwise the lock for everyone.';
revoke all on function private.lesson_locked_for(uuid, text) from public, anon, authenticated;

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
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  v_susp := exists (select 1 from public.student_suspensions x where x.user_id = v_uid);
  return query
  select r.module_id,
         private.module_open_for(v_uid, r.module_id),
         case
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
  'Per module (module_id 1 = "Module 0"): open for the caller?, why (suspended / open_for_you / locked_for_you / released / scheduled / not_released), scheduled time, has content.';
revoke all on function public.my_module_access() from public, anon, authenticated;
grant execute on function public.my_module_access() to authenticated;

do $$
begin
  if pg_get_functiondef('private.module_open_for(uuid,smallint)'::regprocedure) ~ 'is_admin'
     or pg_get_functiondef('private.module_opened_for(uuid,smallint)'::regprocedure) ~ 'is_admin'
     or pg_get_functiondef('private.lesson_locked_for(uuid,text)'::regprocedure) ~ 'is_admin'
     or pg_get_functiondef('public.my_module_access()'::regprocedure) ~ 'is_admin' then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
