-- =============================================================================
-- ROLLBACK 20261210004900 — remove the stored evaluation report
-- =============================================================================
-- Restores the four functions exactly as 20261210004800 left them and drops the report column (stored reports are
-- deleted; marks and feedback stay). Only with approval.
-- =============================================================================

begin;

create or replace function public.assignment_ai_record(
  p_upload uuid, p_result jsonb, p_error text, p_retry_seconds integer,
  p_model text, p_prompt_version text, p_input_tokens integer, p_output_tokens integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  m        private.assignment_ai_marks%rowtype;
  v_marks  numeric;
  v_err    text := nullif(left(btrim(coalesce(p_error, '')), 200), '');
  v_wait   integer := greatest(30, least(coalesce(p_retry_seconds, 120), 86400));
  v_strs   jsonb;
  v_imps   jsonb;
begin
  select * into m from private.assignment_ai_marks where upload_id = p_upload for update;
  if not found or m.status <> 'marking' then
    return jsonb_build_object('recorded', false, 'reason', 'not_claimed');
  end if;

  if v_err is null then
    begin
      v_marks := (p_result ->> 'marks')::numeric;
    exception when others then
      v_marks := null;
    end;
    if v_marks is null or not exists (select 1 from private.assignment_rubric_levels r
                                        where r.assignment_id = m.assignment_id and r.marks = v_marks)
       or coalesce(btrim(p_result ->> 'feedback'), '') = '' then
      v_err := 'bad_output: mark not on the marking scheme or no feedback';
    end if;
  end if;

  if v_err is null then
    select coalesce(jsonb_agg(left(btrim(e), 400)), '[]'::jsonb) into v_strs
      from (select jsonb_array_elements_text(case when jsonb_typeof(p_result -> 'strengths') = 'array' then p_result -> 'strengths' else '[]'::jsonb end) as e limit 5) t
     where btrim(e) <> '';
    select coalesce(jsonb_agg(left(btrim(e), 400)), '[]'::jsonb) into v_imps
      from (select jsonb_array_elements_text(case when jsonb_typeof(p_result -> 'improvements') = 'array' then p_result -> 'improvements' else '[]'::jsonb end) as e limit 5) t
     where btrim(e) <> '';
    update private.assignment_ai_marks
       set status = 'marked', marks = v_marks,
           feedback = left(btrim(p_result ->> 'feedback'), 3000),
           strengths = v_strs, improvements = v_imps,
           rationale = left(nullif(btrim(coalesce(p_result ->> 'level_reason', '')), ''), 4000),
           flags = jsonb_build_object('answer_contains_instructions',
                                      coalesce(p_result -> 'answer_contains_instructions' = 'true'::jsonb, false)),
           model = left(p_model, 100), prompt_version = left(p_prompt_version, 40),
           input_tokens = p_input_tokens, output_tokens = p_output_tokens,
           marked_at = now(), claimed_at = null, last_error = null
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'marked', 'marks', v_marks);
  end if;

  if left(v_err, 5) = 'wait_' then
    update private.assignment_ai_marks
       set status = 'pending', attempts = greatest(0, attempts - 1), next_attempt_at = now() + make_interval(secs => v_wait),
           claimed_at = null, last_error = v_err
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'pending');
  end if;

  if m.attempts >= 5 then
    update private.assignment_ai_marks
       set status = 'failed', claimed_at = null, last_error = v_err, model = left(p_model, 100)
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'failed');
  end if;
  update private.assignment_ai_marks
     set status = 'pending', claimed_at = null, last_error = v_err,
         next_attempt_at = now() + make_interval(secs => greatest(v_wait, 60 * power(3, m.attempts - 1)::integer))
   where upload_id = p_upload;
  return jsonb_build_object('recorded', true, 'status', 'pending');
end;
$$;

create or replace function public.assignment_ai_request_preview(p_user uuid, p_upload uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.assignment_uploads%rowtype;
begin
  if p_user is null or not private.is_admin(p_user) then
    return jsonb_build_object('ok', false, 'reason', 'admin_only');
  end if;
  select * into u from private.assignment_uploads where id = p_upload;
  if not found or u.user_id <> p_user then
    return jsonb_build_object('ok', false, 'reason', 'unknown_upload');
  end if;
  if not u.blocking_ok then
    return jsonb_build_object('ok', false, 'reason', 'file_not_accepted');
  end if;
  insert into private.assignment_ai_marks (upload_id, assignment_id, user_id, purpose)
  values (u.id, u.assignment_id, u.user_id, 'admin_preview')
  on conflict (upload_id) do update
     set status = 'pending', attempts = 0, next_attempt_at = now(), claimed_at = null, last_error = null,
         marks = null, feedback = null, strengths = '[]'::jsonb, improvements = '[]'::jsonb, rationale = null,
         flags = '{}'::jsonb, marked_at = null
   where private.assignment_ai_marks.purpose = 'admin_preview'
     and private.assignment_ai_marks.status <> 'marking';
  return jsonb_build_object('ok', true);
end;
$$;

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
                                                        'marked_at', m.marked_at)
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
                                                                                     'marked_at', m.marked_at, 'last_error', m.last_error)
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

create or replace function public.admin_assignment_ai_marks(p_assignment text, p_user uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  a private.assignments%rowtype;
begin
  perform private.require_admin();
  select * into a from private.assignments where id = p_assignment;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'released', a.marks_released,
    'released_at', a.marks_released_at,
    'total_marks', a.total_marks,
    'counts', (select jsonb_build_object(
                        'pending', count(*) filter (where m.status = 'pending'),
                        'marking', count(*) filter (where m.status = 'marking'),
                        'marked', count(*) filter (where m.status = 'marked'),
                        'failed', count(*) filter (where m.status = 'failed'),
                        'average', round(avg(m.marks) filter (where m.status = 'marked'), 2))
                 from private.assignment_ai_marks m
                 join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
                where m.assignment_id = a.id and m.purpose = 'submission'),
    'marks', (select coalesce(jsonb_agg(jsonb_build_object(
                       'user_id', m.user_id, 'upload_id', m.upload_id, 'status', m.status, 'marks', m.marks,
                       'feedback', m.feedback, 'strengths', m.strengths, 'improvements', m.improvements,
                       'rationale', m.rationale, 'flags', m.flags, 'model', m.model, 'prompt_version', m.prompt_version,
                       'input_tokens', m.input_tokens, 'output_tokens', m.output_tokens, 'attempts', m.attempts,
                       'last_error', m.last_error, 'next_attempt_at', m.next_attempt_at, 'marked_at', m.marked_at)
                       order by m.created_at), '[]'::jsonb)
                from private.assignment_ai_marks m
                join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
               where m.assignment_id = a.id and m.purpose = 'submission'
                 and (p_user is null or m.user_id = p_user)));
end;
$$;

alter table private.assignment_ai_marks drop column if exists report;

do $$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'private' and table_name = 'assignment_ai_marks' and column_name = 'report')
     or pg_get_functiondef('public.my_assignments()'::regprocedure) like '%m.report%' then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
