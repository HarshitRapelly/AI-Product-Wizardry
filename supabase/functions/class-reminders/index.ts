/**
 * Edge Function "class-reminders" — called every 5 minutes by the pg_cron job of migration 20261201002600.
 * Sends class reminder emails through Brevo 2 days and 1 day before each class, and on the day at 2:45 PM
 * (1 h 55 min before a 4:40 PM class; migration 20261204002800). Subjects say today / tomorrow from the real dates.
 *
 * Deploy (no Docker needed; the caller is checked with a shared secret, not a user JWT):
 *   npx supabase functions deploy class-reminders --project-ref <ref> --use-api --no-verify-jwt
 *
 * Secrets (Supabase dashboard → Edge Functions → Secrets):
 *   REMINDER_CRON_SECRET  shared secret; the same value is in Vault as class_reminders_secret (set by the admin setup)
 *   REMINDERS_MODE        dry (default: counts only, sends nothing) | test (samples to REMINDER_TEST_TO only) | live
 *   BREVO_API_KEY         Brevo → Settings → SMTP & API → API keys (needed for test and live)
 *   REMINDER_SENDER       e.g. AI Product Wizardry <team@aiproductwizardry.com>
 *   REMINDER_REPLY_TO     an inbox that receives replies (the domain has no mailbox)
 *   REMINDER_TEST_TO      where test / preview emails go (never students)
 *   REMINDER_ADMIN_TO     optional: admin addresses, comma-separated; after each live run they get one summary
 *                         email (counts per class and reminder, never student addresses)
 *   REMINDER_SITE_URL     optional, default https://aiproductwizardry.com
 * SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
 *
 * Request body (optional): {"preview": "48h" | "24h" | "2h"} sends one sample of the next class to
 * REMINDER_TEST_TO, in any mode; {"preview": "summary"} sends a sample admin summary to REMINDER_ADMIN_TO.
 * Responses contain counts and class titles only — never addresses.
 */
import { createClient } from 'npm:@supabase/supabase-js@2';
import {
  buildEmail, buildSummaryEmail, parseAddress, parseAddressList, summariseRun, type ReminderClass, type ReminderKind,
} from './email.ts';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const KINDS: ReminderKind[] = ['48h', '24h', '2h'];
const BATCH = 500;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

interface Version { to: { email: string; name?: string }[]; subject: string; htmlContent: string }

/** One Brevo call with up to 1000 message versions; returns one message id per version. */
async function brevoSend(versions: Version[], tag = 'class-reminder'): Promise<{ ok: true; ids: string[] } | { ok: false; error: string }> {
  const sender = parseAddress(env('REMINDER_SENDER'));
  const replyTo = parseAddress(env('REMINDER_REPLY_TO'));
  if (!sender) return { ok: false, error: 'REMINDER_SENDER is missing or invalid' };
  try {
    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: { 'api-key': env('BREVO_API_KEY'), 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({
        sender, ...(replyTo ? { replyTo } : {}),
        subject: versions[0].subject, htmlContent: versions[0].htmlContent,
        messageVersions: versions,
        tags: [tag],
      }),
    });
    const text = await res.text();
    if (!res.ok) return { ok: false, error: `Brevo ${res.status}: ${text.slice(0, 300)}` };
    const body = JSON.parse(text) as { messageId?: string; messageIds?: string[] };
    const ids = body.messageIds ?? (body.messageId ? [body.messageId] : []);
    return { ok: true, ids };
  } catch (e) {
    return { ok: false, error: `Brevo request failed: ${String(e).slice(0, 300)}` };
  }
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!sameSecret(req.headers.get('x-reminder-secret') ?? '', env('REMINDER_CRON_SECRET'))) return json({ error: 'unauthorized' }, 401);

  const mode = env('REMINDERS_MODE') === 'live' ? 'live' : env('REMINDERS_MODE') === 'test' ? 'test' : 'dry';
  const site = env('REMINDER_SITE_URL') || 'https://aiproductwizardry.com';
  const testTo = parseAddress(env('REMINDER_TEST_TO'));
  const admins = parseAddressList(env('REMINDER_ADMIN_TO'));
  const body = await req.json().catch(() => ({})) as { preview?: string };
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });

  /** One summary email per admin (each gets their own copy). */
  const sendSummary = async (mail: { subject: string; html: string }) =>
    brevoSend(admins.map((a) => ({ to: [a], subject: mail.subject, htmlContent: mail.html })), 'class-reminder-summary');

  // Preview of the admin summary with sample numbers, to the admin addresses only.
  if (body.preview === 'summary') {
    if (!admins.length || !env('BREVO_API_KEY')) return json({ error: 'REMINDER_ADMIN_TO and BREVO_API_KEY are needed for a summary preview' }, 400);
    const mail = buildSummaryEmail([{ title: 'Class 2 · Module 1: Sample', startAt: new Date(Date.now() + 48 * 3_600_000).toISOString(), kind: '48h', sent: 25, failed: 0 }]);
    const r = await sendSummary({ subject: `[Preview · sample numbers] ${mail.subject}`, html: mail.html });
    return r.ok ? json({ preview: 'summary', sent_to_admins: admins.length }) : json({ error: r.error }, 502);
  }

  // Preview: one sample of the next class, to the test address only.
  if (body.preview) {
    const kind = body.preview as ReminderKind;
    if (!KINDS.includes(kind)) return json({ error: 'preview must be 48h, 24h or 2h' }, 400);
    if (!testTo || !env('BREVO_API_KEY')) return json({ error: 'REMINDER_TEST_TO and BREVO_API_KEY are needed for a preview' }, 400);
    const { data, error } = await db.from('cohort_events').select('title, start_at, end_at, location')
      .eq('is_published', true).eq('category', 'live_session').eq('all_day', false)
      .gt('start_at', new Date().toISOString()).order('start_at', { ascending: true }).limit(1);
    if (error) return json({ error: `database: ${error.message}` }, 500);
    if (!data?.length) return json({ error: 'no upcoming class' }, 404);
    const c = data[0];
    const cls: ReminderClass = { title: c.title, startAt: c.start_at, endAt: c.end_at, location: c.location };
    const mail = buildEmail(kind, cls, 'Test Student', site);
    const r = await brevoSend([{ to: [testTo], subject: `[Preview] ${mail.subject}`, htmlContent: mail.html }]);
    return r.ok ? json({ preview: kind, class: c.title, sent_to_test_address: true }) : json({ error: r.error }, 502);
  }

  const { data: due, error: dueErr } = await db.rpc('class_reminders_preview', { p_now: null });
  if (dueErr) return json({ error: `database: ${dueErr.message}` }, 500);
  const summary = (due ?? []).map((d: { title: string; class_start_at: string; kind: string; recipients: number }) =>
    ({ class: d.title, starts: d.class_start_at, kind: d.kind, recipients: d.recipients }));

  if (mode === 'dry') {
    console.log(`dry run: ${summary.length} class reminder group(s) due`);
    return json({ mode, due: summary, admin_summary_recipients: admins.length });
  }
  if (!env('BREVO_API_KEY')) return json({ mode, error: 'BREVO_API_KEY is not set', due: summary }, 500);

  if (mode === 'test') {
    // One sample per due class and kind, to the test address only; nothing is recorded as sent.
    if (!testTo) return json({ mode, error: 'REMINDER_TEST_TO is not set', due: summary }, 500);
    let sent = 0;
    for (const d of due ?? []) {
      const mail = buildEmail(d.kind as ReminderKind, { title: d.title, startAt: d.class_start_at, endAt: d.class_end_at, location: d.location }, 'Test Student', site);
      const r = await brevoSend([{ to: [testTo], subject: `[Test · ${d.recipients} students] ${mail.subject}`, htmlContent: mail.html }]);
      if (r.ok) sent++;
      else return json({ mode, error: r.error, due: summary }, 502);
    }
    return json({ mode, due: summary, samples_sent: sent });
  }

  // Live: claim due reminders, send them in batches, record the result of each.
  const { data: claimed, error: claimErr } = await db.rpc('class_reminders_claim', { p_now: null, p_limit: 900 });
  if (claimErr) return json({ mode, error: `database: ${claimErr.message}` }, 500);
  const rows = (claimed ?? []) as { send_id: number; kind: ReminderKind; email: string; full_name: string | null;
    title: string; class_start_at: string; class_end_at: string | null; location: string | null; applicant?: boolean }[];
  let sent = 0, failed = 0;
  const accepted: boolean[] = [];
  for (let i = 0; i < rows.length; i += BATCH) {
    const chunk = rows.slice(i, i + BATCH);
    const versions = chunk.map((r) => {
      const mail = buildEmail(r.kind, { title: r.title, startAt: r.class_start_at, endAt: r.class_end_at, location: r.location }, r.full_name, site, r.applicant === true);
      return { to: [{ email: r.email, ...(r.full_name ? { name: r.full_name } : {}) }], subject: mail.subject, htmlContent: mail.html };
    });
    const res = await brevoSend(versions);
    const results = chunk.map((r, j) => res.ok
      ? { id: r.send_id, status: 'sent', message_id: res.ids[j] ?? null, error: null }
      : { id: r.send_id, status: 'failed', message_id: null, error: res.error });
    const { error: finErr } = await db.rpc('class_reminders_finish', { p_results: results });
    if (finErr) console.error(`could not record results: ${finErr.message}`);
    if (res.ok) sent += chunk.length; else { failed += chunk.length; console.error(res.error); }
    chunk.forEach(() => accepted.push(res.ok));
  }
  console.log(`live: ${rows.length} claimed, ${sent} sent, ${failed} failed`);

  // Admin summary: only when something was sent or failed in this run. Its own failure never affects the students' emails.
  let adminSummary = 'not configured';
  if (rows.length && admins.length) {
    const r = await sendSummary(buildSummaryEmail(summariseRun(rows, accepted)));
    adminSummary = r.ok ? 'sent' : 'failed';
    if (!r.ok) console.error(`admin summary: ${r.error}`);
  } else if (admins.length) adminSummary = 'nothing to report';
  return json({ mode, due: summary, claimed: rows.length, sent, failed, admin_summary: adminSummary });
});
