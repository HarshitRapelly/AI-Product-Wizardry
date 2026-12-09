-- =============================================================================
-- 20261209004000 — A student's confirmed email change carries over to the invite list
-- =============================================================================
-- Run AFTER 20261130002300 (registration allowlist) and 20261204003000 (reminders to invited emails).
-- Single transaction; re-runnable.
--
-- WHY (requested 9 Dec 2026): students may change their sign-in email on the Profile page (Supabase Auth sends a
--   confirmation link; auth.users.email changes only once it is confirmed). The class reminders treat an email on
--   private.registration_allowlist that no registered account uses as "invited, not registered yet" — so after a
--   change the OLD address would keep getting invitation reminders. The invite list follows the change instead.
--
-- WHAT IT CHANGES
--   private.follow_email_change_in_allowlist() + trigger aiw_email_change_follows_allowlist (AFTER UPDATE OF email
--     ON auth.users, only when the email really changed): for a REGISTERED student (student_registrations row)
--     whose old email is on the invite list and whose new email is not, the list entry is renamed to the new email
--     (source / added_at / added_by kept; the note records the change). Admin accounts and people without a
--     registration are not touched. Any problem is logged as a warning and NEVER blocks the email change itself.
--   private.class_reminder_sends.invited_email foreign key: ON UPDATE CASCADE added (ON DELETE CASCADE kept), so
--     reminders already sent to the invited address stay linked to the renamed entry (no duplicate reminder).
--
-- WHAT IT DOES NOT CHANGE
--   No reminder function, no allowlist rule for NEW registrations, no RLS policy or grant. profiles.email still
--   follows auth.users through the existing sync_profile_email trigger (Migration 1).
--
-- ROLLBACK: supabase/rollback/20261209004000_email_change_follows_invite_list.down.sql
-- VERIFY:   supabase/tests/20261209004000_email_change_follows_invite_list_readonly_verification.sql
-- TESTS:    supabase/tests/email_change_allowlist_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regclass('private.registration_allowlist') is null
     or not exists (select 1 from information_schema.columns
                     where table_schema = 'private' and table_name = 'class_reminder_sends' and column_name = 'invited_email') then
    raise exception '20261130002300 and 20261204003000 must be applied first';
  end if;
end $$;

-- 1. Reminder send log keeps pointing at the renamed invite-list entry ----------------------------
alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_invited_email_fkey;
alter table private.class_reminder_sends
  add constraint class_reminder_sends_invited_email_fkey
  foreign key (invited_email) references private.registration_allowlist (email) on update cascade on delete cascade;

-- 2. Rename the invite-list entry when a registered student's email changes --------------------
create or replace function private.follow_email_change_in_allowlist()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text := lower(btrim(coalesce(old.email, '')));
  v_new text := lower(btrim(coalesce(new.email, '')));
begin
  if v_old = '' or v_new = '' or v_old = v_new then
    return new;
  end if;
  if not exists (select 1 from public.student_registrations r where r.user_id = new.id)
     or exists (select 1 from private.admin_users a where a.user_id = new.id) then
    return new;
  end if;
  begin
    update private.registration_allowlist a
       set email = v_new,
           note  = left(concat_ws(' · ', nullif(a.note, ''), 'email changed by the student on ' || to_char(now(), 'YYYY-MM-DD')), 300)
     where a.email = v_old
       and not exists (select 1 from private.registration_allowlist b where b.email = v_new);
  exception when others then
    raise warning 'aiw: invite list not updated after the email change of % (%)', new.id, sqlerrm;
  end;
  return new;
end;
$$;

comment on function private.follow_email_change_in_allowlist() is
  'AFTER UPDATE OF email on auth.users: a registered student''s invite-list entry follows their confirmed new email. Never blocks the change.';

revoke all on function private.follow_email_change_in_allowlist() from public, anon, authenticated;

drop trigger if exists aiw_email_change_follows_allowlist on auth.users;
create trigger aiw_email_change_follows_allowlist
  after update of email on auth.users
  for each row
  when (old.email is distinct from new.email)
  execute function private.follow_email_change_in_allowlist();

-- Self-checks ------------------------------------------------------------------------------------
do $$
begin
  if (select confupdtype from pg_constraint where conrelid = 'private.class_reminder_sends'::regclass
        and conname = 'class_reminder_sends_invited_email_fkey') <> 'c' then
    raise exception 'invited_email foreign key must cascade updates';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'auth.users'::regclass and tgname = 'aiw_email_change_follows_allowlist') then
    raise exception 'email change trigger missing';
  end if;
end $$;

commit;
