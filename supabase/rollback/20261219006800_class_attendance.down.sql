-- ROLLBACK of 20261219006800_class_attendance — removes the attendance tables and functions.
-- DELETES every synced attendance mark (the Google Sheet stays the master copy, so a later re-apply + sync restores
-- them). Undeploy or stop the Edge Function "attendance-sync" first, or its calls fail with "function not found".
begin;

drop function if exists public.admin_attendance();
drop function if exists public.my_attendance();
drop function if exists public.attendance_sync(jsonb);
drop function if exists private.attendance_try_date(text);
drop table if exists private.class_attendance;
drop table if exists private.attendance_syncs;
drop table if exists private.attendance_classes;

do $$
begin
  if to_regclass('private.class_attendance') is not null or to_regprocedure('public.attendance_sync(jsonb)') is not null then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
