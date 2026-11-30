-- Test counter for year 2098 (committed so every parallel session draws from the same sequence).
select private.student_id_sequence_v3('OF', 2098) as fixture;
