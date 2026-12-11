-- =============================================================================
-- ROLLBACK 20261210004800 — remove AI marking
-- =============================================================================
-- Stops the scheduler, restores public.my_assignments() exactly as 20261210004700 left it and drops the AI-marking
-- functions, trigger, table (ALL AI marks and feedback are deleted) and the release columns. Uploads, submissions and
-- everything else stay. Vault secrets assignment_marking_url / assignment_marking_secret and the Edge Function
-- secrets are left in place (remove them by hand if wanted). Only with approval.
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'assignment-marking') then
    perform cron.unschedule('assignment-marking');
  end if;
end $$;

create or replace function public.my_assignments()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'You must be signed in' using errcode = '28000';
  end if;
  if not private.is_registered(v_uid) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(x.item order by x.module_id)
      from (
        select a.module_id,
               case when st.state = 'locked' then
                 jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'state', 'locked',
                                    'due_at', private.assignment_due_for(v_uid, a.id))
               else
                 jsonb_build_object(
                   'id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'task', a.task,
                   'instructions', a.instructions, 'template', a.template, 'file_rules', a.file_rules,
                   'total_marks', a.total_marks,
                   'state', st.state,
                   'draft', a.status = 'draft',
                   'is_admin', private.is_admin(v_uid),
                   'due_at', private.assignment_due_for(v_uid, a.id),
                   'extended', exists (select 1 from private.assignment_extensions e where e.assignment_id = a.id and e.user_id = v_uid),
                   'reopened', exists (select 1 from private.submitted_assignments s
                                        where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is not null),
                   'submission', (select jsonb_build_object('submitted_at', s.submitted_at, 'status', s.status, 'upload_id', u.id,
                                                            'file_name', u.file_name, 'storage_path', u.storage_path,
                                                            'product_type', u.product_type, 'checks', u.checks)
                                    from private.submitted_assignments s
                                    join private.assignment_uploads u on u.id = s.upload_id
                                   where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is null),
                   'latest_upload', (select jsonb_build_object('upload_id', u.id, 'file_name', u.file_name, 'storage_path', u.storage_path,
                                                               'checked_at', u.checked_at, 'product_type', u.product_type,
                                                               'blocking_ok', u.blocking_ok, 'checks', u.checks,
                                                               'pages', u.pages, 'words', u.words)
                                       from private.assignment_uploads u
                                      where u.assignment_id = a.id and u.user_id = v_uid
                                        and not exists (select 1 from private.submitted_assignments s where s.upload_id = u.id)
                                        and u.checked_at > coalesce((select max(s.reopened_at) from private.submitted_assignments s
                                                                      where s.assignment_id = a.id and s.user_id = v_uid), '-infinity'::timestamptz)
                                      order by u.checked_at desc
                                      limit 1),
                   'next_upload', (select coalesce(max((substring(o.name from 'upload-([0-9]{2})\.(pdf|docx)$'))::int), 0) + 1
                                     from storage.objects o
                                    where o.bucket_id = 'assignment-files' and o.name like v_uid::text || '/' || a.id || '/%'),
                   'max_uploads', 30)
               end as item
          from private.assignments a
          cross join lateral (select private.assignment_state_for(v_uid, a.id) as state) st
         where st.state <> 'not_found'
      ) x), '[]'::jsonb);
end;
$$;
comment on function public.my_assignments() is
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Never includes the marking scheme (rubric levels, evaluation note), sample answers or marker notes.';
revoke all on function public.my_assignments() from public, anon, authenticated;
grant execute on function public.my_assignments() to authenticated;

drop function if exists private.assignment_marking_kick();
drop function if exists public.admin_requeue_ai_mark(uuid, text);
drop function if exists public.admin_set_assignment_marks_release(text, boolean, text);
drop function if exists public.admin_assignment_ai_marks(text, uuid);
drop function if exists public.assignment_ai_record(uuid, jsonb, text, integer, text, text, integer, integer);
drop function if exists public.assignment_ai_claim(integer, uuid, uuid);
drop function if exists public.assignment_ai_request_preview(uuid, uuid);
drop function if exists public.assignment_ai_is_admin(uuid);
drop trigger if exists submitted_assignments_queue_ai_mark on private.submitted_assignments;
drop function if exists private.assignment_queue_ai_mark();
drop table if exists private.assignment_ai_marks;
alter table private.assignments drop column if exists marks_released_at;
alter table private.assignments drop column if exists marks_released;

do $$
begin
  if to_regclass('private.assignment_ai_marks') is not null
     or pg_get_functiondef('public.my_assignments()'::regprocedure) like '%assignment_ai_marks%' then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
