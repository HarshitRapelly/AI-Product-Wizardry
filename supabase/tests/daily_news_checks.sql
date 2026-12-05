-- =============================================================================
-- 20261205003100 verification — daily news (5 headlines a day from public feeds)
-- =============================================================================
-- Everything runs inside a transaction and is ROLLED BACK: the news rows of the database are cleared first (so
-- the results do not depend on what the feeds said today), test articles are added, and nothing is fetched from
-- the internet. Local / staging databases. Creates two throw-away accounts (no student registration, so no
-- student ID is used).
-- Success: the last block raises the notice "ALL DAILY NEWS CHECKS PASSED".
-- =============================================================================

begin;

delete from private.news_items;     -- picks go with them (cascade)
delete from private.news_fetches;

insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8031-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'news-admin@example.test',   now(), '{"full_name":"News Admin"}', now(), now()),
  ('00000000-0000-4000-8031-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'news-student@example.test', now(), '{"full_name":"News Student"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8031-000000000001', 'daily news test');

-- ===========================================================================
-- A. Feed text decoding
-- ===========================================================================
do $$
begin
  if private.news_text('Burn &amp;#038; Bust: &lt;em&gt;A&lt;/em&gt; &amp; It&amp;#8217;s') <> 'Burn & Bust: A & It’s' then
    raise exception 'FAIL A: CDATA title with HTML and numeric entities';
  end if;
  if private.news_text('It’s &amp; more &amp;nbsp; &amp;#x2014; done') <> 'It’s & more — done' then
    raise exception 'FAIL A: named and hex entities (got %)', private.news_text('It’s &amp; more &amp;nbsp; &amp;#x2014; done');
  end if;
  if private.news_text('  a
     b  ') <> 'a b' or private.news_text(null) <> '' then
    raise exception 'FAIL A: whitespace and null';
  end if;
  if private.news_text('https://x.test/a?b=1&amp;c=2') <> 'https://x.test/a?b=1&c=2' then
    raise exception 'FAIL A: link with &';
  end if;
end $$;

-- ===========================================================================
-- B. Storing a feed: what is kept, what is skipped and why
-- ===========================================================================
do $$
declare
  doc xml := xmlparse(document $x$<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
<item><title><![CDATA[Shipping AI features &#038; <em>evals</em>]]></title><link>https://news.example.test/ok-1</link>
  <pubDate>Mon, 30 Nov 2026 10:00:00 +0000</pubDate><dc:creator><![CDATA[Jane Writer]]></dc:creator></item>
<item><title>Wire story</title><link>https://news.example.test/ap-1</link><pubDate>Mon, 30 Nov 2026 09:00:00 +0000</pubDate>
  <dc:creator>The Associated Press</dc:creator></item>
<item><title>Something happened (AP)</title><link>https://news.example.test/ap-2</link><pubDate>Mon, 30 Nov 2026 08:00:00 +0000</pubDate></item>
<item><title>Members only deep dive</title><link>https://news.example.test/paid-1</link><pubDate>Mon, 30 Nov 2026 07:00:00 +0000</pubDate>
  <content:encoded><![CDATA[<p>Preview text.</p><p class="button-wrapper"><a href="https://news.example.test/paid-1"><span>Read more</span></a></p>]]></content:encoded></item>
<item><title>The Senate debates AI rules</title><link>https://news.example.test/off-1</link><pubDate>Mon, 30 Nov 2026 06:00:00 +0000</pubDate></item>
<item><title>Chipotle launches an AI ordering assistant</title><link>https://news.example.test/ok-2</link><pubDate>Mon, 30 Nov 2026 05:00:00 +0000</pubDate></item>
<item><title>No link</title><pubDate>Mon, 30 Nov 2026 05:00:00 +0000</pubDate></item>
<item><title>Plain http link</title><link>http://news.example.test/http-1</link><pubDate>Mon, 30 Nov 2026 05:00:00 +0000</pubDate></item>
<item><title>Bad date</title><link>https://news.example.test/bad-date</link><pubDate>not a date</pubDate></item>
<item><title>Duplicate of the first</title><link>https://news.example.test/ok-1</link><pubDate>Mon, 30 Nov 2026 04:00:00 +0000</pubDate></item>
<item><title>Dated in the future</title><link>https://news.example.test/future-1</link><pubDate>Fri, 01 Jan 2100 00:00:00 +0000</pubDate></item>
</channel></rss>$x$);
  r record;
begin
  select * into r from private.news_store('techcrunch_ai', doc);
  if r.items_found <> 11 or r.items_new <> 7 then
    raise exception 'FAIL B: found 11 / new 7 expected (got % / %)', r.items_found, r.items_new;
  end if;
  if (select title from private.news_items where url = 'https://news.example.test/ok-1') <> 'Shipping AI features & evals'
     or (select author from private.news_items where url = 'https://news.example.test/ok-1') <> 'Jane Writer' then
    raise exception 'FAIL B: title / author decoded';
  end if;
  if (select string_agg(split_part(url, '/', 4) || '=' || coalesce(skip_reason, 'ok'), ',' order by url) from private.news_items where url like 'https://news.example.test/%')
     <> 'ap-1=associated_press,ap-2=associated_press,future-1=ok,off-1=off_topic,ok-1=ok,ok-2=ok,paid-1=paid' then
    raise exception 'FAIL B: skip reasons (got %)', (select string_agg(split_part(url, '/', 4) || '=' || coalesce(skip_reason, 'ok'), ',' order by url) from private.news_items where url like 'https://news.example.test/%');
  end if;
  if (select published_at from private.news_items where url = 'https://news.example.test/future-1') > now() then
    raise exception 'FAIL B: a future date is stored as now';
  end if;
  -- "Chipotle" is not the word "chip": whole words only
  if (select skip_reason from private.news_items where url = 'https://news.example.test/ok-2') is not null then
    raise exception 'FAIL B: whole-word skip list';
  end if;
  select * into r from private.news_store('techcrunch_ai', doc);
  if r.items_new <> 0 then
    raise exception 'FAIL B: reading the same feed again adds nothing';
  end if;
  delete from private.news_items where url like 'https://news.example.test/%';
end $$;

-- ===========================================================================
-- C. Daily pick (test year 2096; the pick is made at 7:00 AM IST)
-- ===========================================================================
insert into private.news_items (source_id, url, title, published_at, skip_reason, hidden_at) values
  ('google_ai',     'https://pick.example.test/g1',  'G1', '2096-03-10 06:00+05:30', null, null),
  ('google_ai',     'https://pick.example.test/g2',  'G2', '2096-03-09 20:00+05:30', null, null),
  ('google_ai',     'https://pick.example.test/g3',  'G3', '2096-03-05 12:00+05:30', null, null),          -- 5 days old
  ('google_ai',     'https://pick.example.test/g4',  'G4', '2096-02-20 12:00+05:30', null, null),          -- older than 7 days
  ('techcrunch_ai', 'https://pick.example.test/t1',  'T1', '2096-03-10 05:00+05:30', null, null),
  ('techcrunch_ai', 'https://pick.example.test/t2',  'T2', '2096-03-10 04:00+05:30', null, null),
  ('techcrunch_ai', 'https://pick.example.test/t3',  'T3', '2096-03-10 03:00+05:30', null, null),
  ('techcrunch_ai', 'https://pick.example.test/t4',  'T4', '2096-03-10 02:00+05:30', null, null),
  ('techcrunch_ai', 'https://pick.example.test/t5',  'T5', '2096-03-10 01:00+05:30', null, null),
  ('techcrunch_ai', 'https://pick.example.test/tx',  'TX', '2096-03-10 06:30+05:30', 'off_topic', null),
  ('techcrunch_ai', 'https://pick.example.test/th',  'TH', '2096-03-10 06:40+05:30', null, now()),          -- hidden by an admin
  ('techcrunch_ai', 'https://pick.example.test/tf',  'TF', '2096-03-10 08:00+05:30', null, null);           -- after the pick time

do $$
declare got text;
begin
  if private.news_pick('2096-03-10', '2096-03-10 07:00+05:30') <> 5 then
    raise exception 'FAIL C: 5 headlines picked';
  end if;
  select string_agg(i.title, ',' order by p.slot) into got
    from private.news_picks p join private.news_items i on i.id = p.item_id where p.day = '2096-03-10';
  -- newest first, one source after the other (Google AI Blog has priority 1)
  if got <> 'G1,T1,G2,T2,T3' then
    raise exception 'FAIL C: day 1 should be G1,T1,G2,T2,T3 — got %', got;
  end if;
  if private.news_pick('2096-03-10', '2096-03-10 07:00+05:30') <> 0 then
    raise exception 'FAIL C: a full day is not changed';
  end if;

  -- Next day: nothing from day 1 again; fresh first (TF, T4, T5), then up to 7 days old (G3); G4 is too old: 4 only
  if private.news_pick('2096-03-11', '2096-03-11 07:00+05:30') <> 4 then
    raise exception 'FAIL C: day 2 should have 4 (only 4 unused articles of the last 7 days)';
  end if;
  select string_agg(i.title, ',' order by p.slot) into got
    from private.news_picks p join private.news_items i on i.id = p.item_id where p.day = '2096-03-11';
  if got <> 'TF,T4,T5,G3' then
    raise exception 'FAIL C: day 2 should be TF,T4,T5,G3 — got %', got;
  end if;

  -- An inactive source is not used
  update private.news_sources set active = false where id = 'google_ai';
  insert into private.news_items (source_id, url, title, published_at) values
    ('google_ai', 'https://pick.example.test/g9', 'G9', '2096-03-12 06:00+05:30');
  if private.news_pick('2096-03-12', '2096-03-12 07:00+05:30') <> 0 then
    raise exception 'FAIL C: inactive source used';
  end if;
  update private.news_sources set active = true where id = 'google_ai';
end $$;

-- ===========================================================================
-- D. What students and admins see (today's date, articles of the last hours)
-- ===========================================================================
delete from private.news_items;
insert into private.news_items (source_id, url, title, published_at) values
  ('google_ai',     'https://today.example.test/g1', 'Today G1', now() - interval '1 hour'),
  ('google_ai',     'https://today.example.test/g2', 'Today G2', now() - interval '5 hours'),
  ('techcrunch_ai', 'https://today.example.test/t1', 'Today T1', now() - interval '2 hours'),
  ('techcrunch_ai', 'https://today.example.test/t2', 'Today T2', now() - interval '3 hours'),
  ('techcrunch_ai', 'https://today.example.test/t3', 'Today T3', now() - interval '4 hours'),
  ('techcrunch_ai', 'https://today.example.test/t4', 'Today T4', now() - interval '6 hours');
do $$
begin
  if private.news_pick((now() at time zone 'Asia/Kolkata')::date, now()) <> 5 then
    raise exception 'FAIL D: 5 picked for today';
  end if;
end $$;

-- a student
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8031-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
declare got text;
begin
  select string_agg(t.title || '/' || t.source, ',' order by t.n) into got
    from public.news_today() with ordinality as t(title, url, source, published_at, day, popup_seen, n);
  if got <> 'Today G1/Google AI Blog,Today T1/TechCrunch,Today T2/TechCrunch,Today T3/TechCrunch,Today G2/Google AI Blog' then
    raise exception 'FAIL D: a student sees today''s 5, newest first, with the source — got %', got;
  end if;
  if exists (select 1 from public.news_today() t where t.url !~ '^https://' or t.day <> (now() at time zone 'Asia/Kolkata')::date) then
    raise exception 'FAIL D: link and day';
  end if;
  begin perform * from public.admin_news_today(); raise exception 'FAIL D: a student used admin_news_today';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_hide_news_item(1); raise exception 'FAIL D: a student hid a headline';
  exception when insufficient_privilege then null; end;
  begin perform * from public.admin_news_sources(); raise exception 'FAIL D: a student used admin_news_sources';
  exception when insufficient_privilege then null; end;
  begin perform * from private.news_items; raise exception 'FAIL D: a student read private.news_items';
  exception when insufficient_privilege then null; end;
  -- the daily pop-up: not seen yet → closed → seen (for this student only); only recent days
  if exists (select 1 from public.news_today() t where t.popup_seen) then
    raise exception 'FAIL D: the pop-up starts as not seen';
  end if;
  perform public.news_popup_dismiss((now() at time zone 'Asia/Kolkata')::date);
  perform public.news_popup_dismiss((now() at time zone 'Asia/Kolkata')::date);   -- twice is fine
  if exists (select 1 from public.news_today() t where not t.popup_seen) then
    raise exception 'FAIL D: after closing, the pop-up is marked seen';
  end if;
  begin perform public.news_popup_dismiss((now() at time zone 'Asia/Kolkata')::date + 1); raise exception 'FAIL D: a future day accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.news_popup_dismiss((now() at time zone 'Asia/Kolkata')::date - 8); raise exception 'FAIL D: an old day accepted';
  exception when invalid_parameter_value then null; end;
  begin perform * from private.news_popup_dismissals; raise exception 'FAIL D: a student read the pop-up table';
  exception when insufficient_privilege then null; end;
  begin perform private.news_tick(); raise exception 'FAIL D: a student ran news_tick';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- an anonymous visitor
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
do $$
begin
  begin perform * from public.news_today(); raise exception 'FAIL D: anon read the news';
  exception when insufficient_privilege then null; end;
  begin perform public.news_popup_dismiss(current_date); raise exception 'FAIL D: anon closed a pop-up';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- an admin hides a headline: it disappears, its place is refilled (Today T4), the audit log has it
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8031-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_id bigint; got text;
begin
  if (select count(*) from public.admin_news_today()) <> 5 then
    raise exception 'FAIL D: admin sees the 5';
  end if;
  if exists (select 1 from public.news_today() t where t.popup_seen) then
    raise exception 'FAIL D: another user''s closed pop-up does not count for this user';
  end if;
  select t.item_id into v_id from public.admin_news_today() t where t.title = 'Today T1';
  if public.admin_hide_news_item(v_id) <> 1 then
    raise exception 'FAIL D: hiding refills the place';
  end if;
  select string_agg(t.title, ',' order by t.n) into got
    from public.news_today() with ordinality as t(title, url, source, published_at, day, popup_seen, n);
  if got <> 'Today G1,Today T2,Today T3,Today G2,Today T4' then
    raise exception 'FAIL D: after hiding T1 the list should be G1,T2,T3,G2,T4 — got %', got;
  end if;
  begin perform public.admin_hide_news_item(v_id); raise exception 'FAIL D: hiding twice';
  exception when no_data_found then null; end;
  if (select count(*) from public.admin_news_sources()) <> 2 then
    raise exception 'FAIL D: admin sees the 2 sources';
  end if;
end $$;
reset role;
do $$
begin
  if not exists (select 1 from private.admin_audit_log l
                  where l.action = 'news_hide' and l.admin_id = '00000000-0000-4000-8031-000000000001'
                    and l.details ->> 'title' = 'Today T1' and (l.details ->> 'refilled')::int = 1) then
    raise exception 'FAIL D: audit log';
  end if;
  if (select hidden_by from private.news_items where title = 'Today T1') <> '00000000-0000-4000-8031-000000000001' then
    raise exception 'FAIL D: hidden_by';
  end if;
end $$;

-- ===========================================================================
-- E. The cron job and the table rules
-- ===========================================================================
do $$
begin
  if not exists (select 1 from cron.job where jobname = 'daily-news' and schedule = '*/10 1-3 * * *' and active
                    and command = 'select private.news_tick()') then
    raise exception 'FAIL E: cron job daily-news (every 10 min, 01:00–03:50 UTC = 6:30–9:20 AM IST)';
  end if;
  begin
    insert into private.news_items (source_id, url, title, published_at) values ('google_ai', 'http://plain.example.test/', 'x', now());
    raise exception 'FAIL E: an http:// link accepted';
  exception when check_violation then null; end;
  begin
    insert into private.news_picks (day, slot, item_id) values (current_date, 6, (select min(id) from private.news_items));
    raise exception 'FAIL E: a 6th place accepted';
  exception when check_violation then null; end;
  raise notice 'ALL DAILY NEWS CHECKS PASSED';
end $$;

rollback;
