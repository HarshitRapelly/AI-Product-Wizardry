-- Rollback of 20261223006900_m1_table_heading.sql: the first column heading back to
-- "Stages of product development life cycle" (no alias). Also redeploy the previous assignment-check function and
-- restore the previous Word template if they were changed with it.
begin;

update private.assignments a
   set template = jsonb_set(a.template, '{table,columns}',
         (select jsonb_agg(case when t.c ->> 'key' = 'stage'
                                then jsonb_build_object('key', 'stage', 'label', 'Stages of product development life cycle')
                                else t.c end order by t.ord)
            from jsonb_array_elements(a.template -> 'table' -> 'columns') with ordinality t(c, ord))),
       updated_at = now()
 where a.id = 'm1-assignment';

update private.assignment_checks
   set message = replace(message, 'Stages of product life cycle', 'Stages of product development life cycle')
 where assignment_id = 'm1-assignment' and id = 'table' and message like '%(Stages of product life cycle ·%';

do $$
begin
  if not exists (select 1 from private.assignments
                  where id = 'm1-assignment'
                    and template -> 'table' -> 'columns' -> 0 = '{"key": "stage", "label": "Stages of product development life cycle"}'::jsonb) then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
