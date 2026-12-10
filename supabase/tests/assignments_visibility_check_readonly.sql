-- =============================================================================
-- Who can see / use the Module 1 assignment right now? Safe on production: it only reads (the same functions the
-- website calls, as each user), keeps its results in a temporary table and ROLLS BACK. Prints counts only, no names.
-- While Module 1 is a draft, expected: admins = all see it, may upload, may have files checked;
-- students = 0 / 0 / 0. After publishing: students for whom Module 1 is open see it.
-- =============================================================================
begin;
create temp table vis (kind text, sees boolean, may_upload boolean, may_check boolean) on commit drop;

do $$
declare
  u      record;
  v_path text;
  v_ctx  jsonb;
begin
  for u in
    select a.user_id as uid, 'admin' as kind from private.admin_users a
    union all
    select r.user_id, 'student' from public.student_registrations r where not private.is_admin(r.user_id)
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.uid, 'role', 'authenticated')::text, true);
    v_path := u.uid::text || '/m1-assignment/upload-01.docx';
    v_ctx := public.assignment_check_context(u.uid, 'm1-assignment', v_path);
    insert into vis values (
      u.kind,
      exists (select 1 from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment'),
      public.assignment_upload_allowed(v_path),
      -- 'file_missing' means every access rule passed (only the file itself is absent in this check)
      coalesce(v_ctx ->> 'reason', 'ok') in ('file_missing', 'ok'));
  end loop;
end $$;

select (select status from private.assignments where id = 'm1-assignment') as m1_status,
       count(*) filter (where kind = 'admin')                                as admins,
       count(*) filter (where kind = 'admin' and sees)                       as admins_see_it,
       count(*) filter (where kind = 'admin' and may_upload)                 as admins_may_upload,
       count(*) filter (where kind = 'admin' and may_check)                  as admins_may_check,
       count(*) filter (where kind = 'student')                              as students,
       count(*) filter (where kind = 'student' and sees)                     as students_see_it,
       count(*) filter (where kind = 'student' and may_upload)               as students_may_upload,
       count(*) filter (where kind = 'student' and may_check)                as students_may_check
  from vis;

rollback;
