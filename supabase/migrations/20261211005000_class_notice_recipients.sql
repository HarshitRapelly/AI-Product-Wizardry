-- =============================================================================
-- 20261211005000 — Recipients for a class-schedule notice (e.g. a cancelled class)
-- =============================================================================
-- Run AFTER 20261210004900. Single transaction; re-runnable.
--
-- public.class_notice_recipients(learning_mode)  service_role only (Edge Function "class-change-notice"):
--   the same people the class reminders email for a class of that mode (20261204003000): registered students
--   (confirmed email, not suspended, not admins), admins, pending / approved applicants, and invited emails that have
--   not registered or applied yet. One row per address. Nothing is stored or changed.
--
-- ROLLBACK: drop function public.class_notice_recipients(text);
-- =============================================================================

begin;

create or replace function public.class_notice_recipients(p_learning_mode text default 'offline')
returns table (email text)
language sql
stable
security definer
set search_path = ''
as $$
  with students as (
    select lower(u.email) as email, coalesce(r.learning_mode, 'offline') as learning_mode
      from public.student_registrations r
      join auth.users u on u.id = r.user_id
     where u.email is not null and u.email_confirmed_at is not null and u.deleted_at is null
       and not exists (select 1 from public.student_suspensions s where s.user_id = r.user_id)
       and not exists (select 1 from private.admin_users a where a.user_id = r.user_id)
  ),
  admins as (
    select lower(u.email) as email, null::text as learning_mode
      from private.admin_users ad
      join auth.users u on u.id = ad.user_id
     where u.email is not null and u.email_confirmed_at is not null and u.deleted_at is null
  ),
  applicants as (
    select a.email, coalesce(a.details ->> 'learning_mode', 'offline') as learning_mode
      from private.registration_applications a
     where a.status in ('pending', 'approved')
       and not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id
                        where lower(u.email) = a.email)
       and not exists (select 1 from auth.users u join private.admin_users ad on ad.user_id = u.id
                        where lower(u.email) = a.email)
       and not exists (select 1 from auth.users u join public.student_suspensions s on s.user_id = u.id
                        where lower(u.email) = a.email)
  ),
  invited as (
    select l.email, 'offline'::text as learning_mode
      from private.registration_allowlist l
     where not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id
                        where lower(u.email) = l.email)
       and not exists (select 1 from auth.users u join private.admin_users ad on ad.user_id = u.id
                        where lower(u.email) = l.email)
       and not exists (select 1 from auth.users u join public.student_suspensions s on s.user_id = u.id
                        where lower(u.email) = l.email)
       and not exists (select 1 from private.registration_applications a
                        where a.email = l.email and a.status in ('pending', 'approved'))
  )
  select distinct x.email
    from (select email, learning_mode from students
          union all select email, learning_mode from admins
          union all select email, learning_mode from applicants
          union all select email, learning_mode from invited) x
   where x.email is not null and x.email <> ''
     and (x.learning_mode is null or x.learning_mode = coalesce(p_learning_mode, 'offline'));
$$;
comment on function public.class_notice_recipients(text) is
  'service_role (Edge Function class-change-notice): who gets a class-schedule notice for a class of this mode — the same people as the class reminders.';
revoke all on function public.class_notice_recipients(text) from public, anon, authenticated;
grant execute on function public.class_notice_recipients(text) to service_role;

do $$
begin
  if has_function_privilege('authenticated', 'public.class_notice_recipients(text)', 'execute')
     or has_function_privilege('anon', 'public.class_notice_recipients(text)', 'execute') then
    raise exception 'grants too wide';
  end if;
end $$;

commit;
