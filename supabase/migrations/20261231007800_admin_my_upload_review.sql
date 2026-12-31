-- =============================================================================
-- 20261231007800 — Admins' own assignment test (student view): see the assignment and its AI marks
-- =============================================================================
-- In student view an admin can upload, preview the AI marking and submit a test of an assignment (never counted as
-- a student). The admin pages (admin_assignment_submission, admin_assignment_ai_marks) deliberately leave admins'
-- own tests out, so after submitting the admin only saw "Waiting for evaluation".
--
-- public.admin_my_upload_review(p_upload): for ONE upload of the calling admin's OWN (no one else's): what the server
-- read from the file (template fields, table, references), the template's table columns, whether it is submitted,
-- and its AI marking (status, mark, feedback, report, the AI's reasoning) — the same data the admin submission page
-- shows for a student. Read only. Admins only (private.require_admin); a student or another admin's upload is refused.
-- Changes no table and no existing function.
-- ROLLBACK: supabase/rollback/20261231007800_admin_my_upload_review.down.sql
-- =============================================================================

begin;

create or replace function public.admin_my_upload_review(p_upload uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_admin();
  u     private.assignment_uploads%rowtype;
  a     private.assignments%rowtype;
begin
  select * into u from private.assignment_uploads where id = p_upload and user_id = v_uid;
  if not found then
    raise exception 'not_found: no such upload of yours' using errcode = '22023';
  end if;
  select * into a from private.assignments where id = u.assignment_id;
  return jsonb_build_object(
    'upload_id', u.id,
    'assignment_id', u.assignment_id,
    'file_name', u.file_name,
    'storage_path', u.storage_path,
    'checked_at', u.checked_at,
    'pages', u.pages,
    'words', u.words,
    'extracted', u.extracted,
    'columns', coalesce(a.template -> 'table' -> 'columns', '[]'::jsonb),
    'submitted_at', (select s.submitted_at from private.submitted_assignments s
                      where s.upload_id = u.id and s.reopened_at is null),
    'ai', (select jsonb_build_object(
                    'purpose', m.purpose, 'status', m.status, 'marks', m.marks, 'total_marks', a.total_marks,
                    'feedback', m.feedback, 'strengths', m.strengths, 'improvements', m.improvements, 'report', m.report,
                    'rationale', m.rationale, 'flags', m.flags, 'last_error', m.last_error, 'model', m.model,
                    'prompt_version', m.prompt_version, 'attempts', m.attempts, 'marked_at', m.marked_at)
             from private.assignment_ai_marks m where m.upload_id = u.id));
end;
$$;
revoke all on function public.admin_my_upload_review(uuid) from public, anon, authenticated;
grant execute on function public.admin_my_upload_review(uuid) to authenticated;

do $$
begin
  if not has_function_privilege('authenticated', 'public.admin_my_upload_review(uuid)', 'execute')
     or has_function_privilege('anon', 'public.admin_my_upload_review(uuid)', 'execute') then
    raise exception 'SELF-CHECK FAILED: grants of public.admin_my_upload_review';
  end if;
end $$;

commit;
