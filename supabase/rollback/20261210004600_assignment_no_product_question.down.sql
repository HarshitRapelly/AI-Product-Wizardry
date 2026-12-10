-- =============================================================================
-- ROLLBACK 20261210004600 — ask "an existing product or your own idea?" again for the Module 1 assignment
-- =============================================================================
-- Puts "asks_product_type": true back into file_rules of 'm1-assignment'. Only useful together with a website and an
-- Edge Function version that show and send the question again: the current website never sends it, and the Edge
-- Function deployed with 20261210004600 ignores this key. Status, uploads and submissions are not touched.
-- =============================================================================

begin;

update private.assignments
   set file_rules = file_rules || '{"asks_product_type": true}'::jsonb, updated_at = now()
 where id = 'm1-assignment'
   and not (file_rules ? 'asks_product_type');

do $$
begin
  if exists (select 1 from private.assignments where id = 'm1-assignment' and not (file_rules ? 'asks_product_type')) then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
