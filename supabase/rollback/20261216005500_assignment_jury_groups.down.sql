-- =============================================================================
-- ROLLBACK 20261216005500 — remove the jury eligibility and groups
-- =============================================================================
-- Removes the two triggers, the admin and helper functions and the two jury tables, and restores
-- public.my_assignments() exactly as 20261210004900 left it (md5 checked). Group memberships are deleted; the
-- automatic ones can be rebuilt by applying the migration again, but moves made by an admin cannot — so this refuses
-- while any admin move exists (write those groups down first, then delete those rows deliberately). Submissions,
-- uploads, quiz attempts and marks are not touched. Only with approval.
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from private.assignment_jury_members where assigned_by = 'admin') then
    raise exception 'refusing: an admin has moved students between jury groups; record those groups first';
  end if;
end $$;

drop trigger if exists assignment_jury_after_quiz on public.quiz_attempts;
drop trigger if exists assignment_jury_after_submit on private.submitted_assignments;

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
                   'result', (select jsonb_build_object('marks', m.marks, 'total_marks', a.total_marks, 'feedback', m.feedback,
                                                        'strengths', m.strengths, 'improvements', m.improvements,
                                                        'report', m.report, 'marked_at', m.marked_at)
                                from private.submitted_assignments s
                                join private.assignment_ai_marks m on m.upload_id = s.upload_id and m.status = 'marked'
                               where a.marks_released and s.assignment_id = a.id and s.user_id = v_uid
                                 and s.reopened_at is null),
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
                                                               'pages', u.pages, 'words', u.words,
                                                               'ai_preview', (select jsonb_build_object('status', m.status, 'marks', m.marks,
                                                                                     'total_marks', a.total_marks, 'feedback', m.feedback,
                                                                                     'strengths', m.strengths, 'improvements', m.improvements,
                                                                                     'rationale', m.rationale, 'flags', m.flags,
                                                                                     'marked_at', m.marked_at, 'last_error', m.last_error,
                                                                                     'report', m.report)
                                                                                from private.assignment_ai_marks m
                                                                               where m.upload_id = u.id and m.purpose = 'admin_preview'
                                                                                 and private.is_admin(v_uid)))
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
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Never includes sample answers or marker notes.';

drop function if exists public.admin_sync_jury_groups(text);
drop function if exists public.admin_move_jury_member(text, uuid, integer, text);
drop function if exists public.admin_assignment_jury(text);
drop function if exists private.assignment_jury_after_quiz();
drop function if exists private.assignment_jury_after_submit();
drop function if exists private.assignment_jury_for(uuid, text);
drop function if exists private.assignment_jury_try_assign(uuid, text);
drop function if exists private.assignment_jury_eligible(uuid, text);
drop function if exists private.assignment_jury_quizzes(text);
drop table if exists private.assignment_jury_members;
drop table if exists private.assignment_jury_groups;

do $$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'my_assignments') <> 'f74dd2ceb65d0620493a515569df0052' then
    raise exception 'rollback: my_assignments() does not match 20261210004900';
  end if;
end $$;

commit;
