-- ROLLBACK of 20270102008000_event_recordings.sql: admin_save_event as in 20261124001100, recording_url dropped
-- (any recording links saved are lost). Single transaction; re-runnable.
begin;

create or replace function public.admin_save_event(p_id bigint, p_event jsonb)
returns public.cohort_events
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_old   public.cohort_events%rowtype;
  v_row   public.cohort_events%rowtype;
  v_key   text;
  v_allowed constant text[] := array['title', 'description', 'category', 'start_at', 'end_at', 'all_day',
                                     'location', 'meeting_url', 'module_number', 'is_published'];
begin
  if p_event is null or jsonb_typeof(p_event) <> 'object' then
    raise exception 'invalid_event:payload' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(p_event) loop
    if not v_key = any (v_allowed) then
      raise exception 'invalid_event:%', v_key using errcode = '22023';
    end if;
  end loop;

  if p_id is null then
    v_row := jsonb_populate_record(null::public.cohort_events, p_event);
    if v_row.title is null or v_row.category is null or v_row.start_at is null then
      raise exception 'invalid_event:required' using errcode = '22023';
    end if;
    insert into public.cohort_events (title, description, category, start_at, end_at, all_day, location,
                                      meeting_url, module_number, is_published, kind, learning_mode)
    values (btrim(v_row.title), nullif(btrim(coalesce(v_row.description, '')), ''), v_row.category, v_row.start_at,
            case when coalesce(v_row.all_day, false) then null else v_row.end_at end,
            coalesce(v_row.all_day, false), nullif(btrim(coalesce(v_row.location, '')), ''),
            nullif(btrim(coalesce(v_row.meeting_url, '')), ''), v_row.module_number,
            coalesce(v_row.is_published, false), 'event', 'offline')
    returning * into v_row;
    perform private.audit(v_admin, 'event_create', null, jsonb_build_object('event', to_jsonb(v_row)));
  else
    select * into v_old from public.cohort_events e where e.id = p_id for update;
    if not found then
      raise exception 'unknown_event' using errcode = '22023';
    end if;
    -- apply only the keys present (title/category/start_at cannot be cleared: NOT NULL)
    v_row := jsonb_populate_record(v_old, p_event);
    update public.cohort_events e
       set title         = btrim(v_row.title),
           description   = nullif(btrim(coalesce(v_row.description, '')), ''),
           category      = v_row.category,
           start_at      = v_row.start_at,
           end_at        = case when v_row.all_day then null else v_row.end_at end,
           all_day       = v_row.all_day,
           location      = nullif(btrim(coalesce(v_row.location, '')), ''),
           meeting_url   = nullif(btrim(coalesce(v_row.meeting_url, '')), ''),
           module_number = v_row.module_number,
           is_published  = v_row.is_published
     where e.id = p_id
    returning * into v_row;
    perform private.audit(v_admin, 'event_update', null, jsonb_build_object('before', to_jsonb(v_old), 'after', to_jsonb(v_row)));
  end if;
  return v_row;
end;
$$;
revoke all on function public.admin_save_event(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.admin_save_event(bigint, jsonb) to authenticated;

alter table public.cohort_events drop constraint if exists cohort_events_recording_url_https;
alter table public.cohort_events drop column if exists recording_url;

commit;
