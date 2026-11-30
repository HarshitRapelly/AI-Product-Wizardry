-- STAGING ONLY. Removes the anchor test student (and its 2097 test ID) and the 2097/2098 test counters.
-- The parallel sessions roll back, so they leave no user, registration or registry row.
begin;
delete from auth.users where id = '00000000-0000-4000-8098-000000000001' and email = 'conc-anchor@example.test';
alter table private.student_id_registry disable trigger student_id_registry_no_change;
delete from private.student_id_registry where user_id = '00000000-0000-4000-8098-000000000001' and id_year = 2097;
alter table private.student_id_registry enable trigger student_id_registry_no_change;
drop sequence if exists private.student_id_seq_v3_of_2097;
drop sequence if exists private.student_id_seq_v3_of_2098;
commit;
