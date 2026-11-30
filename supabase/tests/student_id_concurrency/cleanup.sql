-- Removes the 2098 test counter. The sessions roll back, so no user, registration or registry row remains.
drop sequence if exists private.student_id_seq_v3_of_2098;
