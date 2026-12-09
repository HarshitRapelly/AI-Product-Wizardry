-- ROLLBACK of 20261209004000 — email changes no longer carry over to the invite list.
-- Removes the trigger and its function, and restores the reminder send-log foreign key as in 20261204003000
-- (ON DELETE CASCADE only). Invite-list entries already renamed stay as they are (they match the student's
-- current email).
begin;

drop trigger if exists aiw_email_change_follows_allowlist on auth.users;
drop function if exists private.follow_email_change_in_allowlist();

alter table private.class_reminder_sends drop constraint if exists class_reminder_sends_invited_email_fkey;
alter table private.class_reminder_sends
  add constraint class_reminder_sends_invited_email_fkey
  foreign key (invited_email) references private.registration_allowlist (email) on delete cascade;

commit;
