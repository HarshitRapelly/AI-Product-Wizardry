/**
 * Edge Function "jury-invite" — emails the students of one jury group their interview details
 * (migration 20261216006000; admin → Jury presentation → "Group & schedule" / "Resend emails").
 *
 * Called by an ADMIN from the browser with their session (verify_jwt on). The function calls the database AS that
 * admin (public.admin_jury_email_payload / admin_jury_record_emails check the admin themselves), so nobody else can
 * trigger emails or read addresses. Responses contain counts only — never addresses.
 *
 * Mode (secret JURY_EMAIL_MODE):
 *   "test" (default)  every email goes to REMINDER_TEST_TO only (subject says who it was for); recorded as "test"
 *   "live"            each student gets their own email (nobody sees other addresses); recorded as "sent"/"failed"
 * Secrets: BREVO_API_KEY, REMINDER_SENDER, REMINDER_REPLY_TO (optional), REMINDER_TEST_TO (test mode),
 *          REMINDER_SITE_URL (optional), JURY_EMAIL_MODE (optional), SUPABASE_URL, SUPABASE_ANON_KEY (provided).
 * Deploy: npx supabase functions deploy jury-invite --project-ref <ref> --use-api
 *
 * Request POST {"group_id": number}   Response {"mode", "sent", "failed", "members"}
 */
import { createClient } from 'npm:@supabase/supabase-js@2';
import { escapeHtml, parseAddress } from '../class-reminders/email.ts';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

interface Member { user_id: string; full_name: string | null; email: string | null }
interface Payload {
  assignment: { id: string; module_number: number; title: string };
  group_no: number;
  interview_at: string;
  duration_minutes: number;
  venue: string | null;
  meeting_url: string | null;
  notes: string | null;
  members: Member[];
}

const TZ = 'Asia/Kolkata';
const fmtDate = (d: Date) => new Intl.DateTimeFormat('en-IN', { timeZone: TZ, weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }).format(d);
const fmtTime = (d: Date) => new Intl.DateTimeFormat('en-IN', { timeZone: TZ, hour: 'numeric', minute: '2-digit', hour12: true }).format(d).toUpperCase();

const listNames = (names: string[]) =>
  names.length <= 1 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;

function build(p: Payload, m: Member, site: string) {
  const e = escapeHtml;
  const start = new Date(p.interview_at);
  const end = new Date(start.getTime() + p.duration_minutes * 60_000);
  const when = `${fmtDate(start)}, ${fmtTime(start)} – ${fmtTime(end)} IST`;
  const name = (m.full_name ?? '').trim() || 'there';
  const mates = p.members.filter((x) => x.user_id !== m.user_id).map((x) => (x.full_name ?? '').trim()).filter(Boolean);
  const subject = `Your jury presentation: ${fmtDate(start)}, ${fmtTime(start)} IST`;
  const what = `Module ${p.assignment.module_number} assignment — ${p.assignment.title}`;
  const portal = `${site}/offline/assignments#jury`;

  const row = (label: string, value: string) => `
            <tr><td style="padding:10px 16px;border-top:1px solid #ebe4d6;font-size:13px;color:#7a8583;width:120px;vertical-align:top">${e(label)}</td>
                <td style="padding:10px 16px;border-top:1px solid #ebe4d6;font-size:14px;color:#1f2d2b">${value}</td></tr>`;
  const rows = [
    row('When', `<b>${e(when)}</b> (${p.duration_minutes} min)`),
    row('Group', `Group ${p.group_no}${mates.length ? ` — with ${e(listNames(mates))}` : ' — on your own'}`),
    p.venue ? row('Venue', e(p.venue)) : '',
    p.meeting_url ? row('Meeting link', `<a href="${e(p.meeting_url)}" style="color:#b3471b">${e(p.meeting_url)}</a>`) : '',
    p.notes ? row('Notes', e(p.notes).replace(/\n/g, '<br>')) : '',
  ].join('');

  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(subject)}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 10px;font-size:19px;font-weight:bold;color:#b3471b">Your jury presentation is scheduled</p>
          <p style="margin:0 0 18px;font-size:15px;line-height:1.5">Hi ${e(name)}, your jury presentation for the ${e(what)} has been scheduled. Here are the details:</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px">
            <tr><td colspan="2" style="padding:12px 16px 4px;font-size:12px;font-weight:bold;letter-spacing:.08em;text-transform:uppercase;color:#7a8583">Interview details</td></tr>
            ${rows}
          </table>
          ${p.meeting_url ? `<p style="margin:22px 0 0"><a href="${e(p.meeting_url)}" style="display:inline-block;background:#b3471b;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Join the meeting</a></p>` : ''}
          <p style="margin:18px 0 0"><a href="${e(portal)}" style="display:inline-block;background:#0f2f2c;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Open your Assignments page</a></p>
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">You are receiving this because you submitted the ${e(what)} and completed the module.</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  const text = [
    'Your jury presentation is scheduled', '',
    `Hi ${name}, your jury presentation for the ${what} has been scheduled.`, '',
    `When: ${when} (${p.duration_minutes} min)`,
    `Group: Group ${p.group_no}${mates.length ? ` — with ${listNames(mates)}` : ' — on your own'}`,
    p.venue ? `Venue: ${p.venue}` : '',
    p.meeting_url ? `Meeting link: ${p.meeting_url}` : '',
    p.notes ? `Notes: ${p.notes}` : '', '',
    `Your Assignments page: ${portal}`,
  ].filter((l, i, a) => l !== '' || a[i - 1] !== '').join('\n');
  return { subject, html, text };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  const jwt = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!jwt) return json({ error: 'unauthorized' }, 401);

  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const groupId = typeof body?.group_id === 'number' && Number.isInteger(body.group_id) && body.group_id > 0 ? body.group_id : null;
  if (!groupId) return json({ error: 'invalid_request' }, 400);

  // As the signed-in admin: the database refuses anyone who is not an admin.
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_ANON_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${jwt}` } },
  });
  const { data, error } = await db.rpc('admin_jury_email_payload', { p_group_id: groupId });
  if (error) {
    const forbidden = /admin_only|42501/.test(`${error.message} ${error.code}`);
    return json({ error: forbidden ? 'forbidden' : 'database' }, forbidden ? 403 : 400);
  }
  const p = data as Payload;

  const mode = env('JURY_EMAIL_MODE') === 'live' ? 'live' : 'test';
  const sender = parseAddress(env('REMINDER_SENDER'));
  const replyTo = parseAddress(env('REMINDER_REPLY_TO'));
  const testTo = parseAddress(env('REMINDER_TEST_TO'));
  if (!sender || !env('BREVO_API_KEY') || (mode === 'test' && !testTo)) return json({ error: 'not_configured', mode }, 500);
  const site = (env('REMINDER_SITE_URL') || 'https://aiproductwizardry.com').replace(/\/+$/, '');

  const results: { user_id: string; status: 'sent' | 'test' | 'failed'; error?: string }[] = [];
  for (const m of p.members) {
    const addr = mode === 'live' ? parseAddress(m.email ?? '') : testTo;
    if (!addr) { results.push({ user_id: m.user_id, status: 'failed', error: 'no valid email address' }); continue; }
    const mail = build(p, m, site);
    const subject = mode === 'test' ? `[Test — for ${(m.full_name ?? 'a student').trim()}] ${mail.subject}` : mail.subject;
    try {
      const res = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: { 'api-key': env('BREVO_API_KEY'), 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({
          sender, ...(replyTo ? { replyTo } : {}), to: [{ email: addr.email }],
          subject, htmlContent: mail.html, textContent: mail.text, tags: ['jury-invite', mode],
        }),
      });
      if (res.ok) results.push({ user_id: m.user_id, status: mode === 'live' ? 'sent' : 'test' });
      else {
        const out = (await res.json().catch(() => ({}))) as { message?: string };
        results.push({ user_id: m.user_id, status: 'failed', error: `HTTP ${res.status}: ${String(out?.message ?? '').slice(0, 150)}` });
      }
    } catch (err) {
      results.push({ user_id: m.user_id, status: 'failed', error: `network: ${String(err).slice(0, 150)}` });
    }
  }

  const rec = await db.rpc('admin_jury_record_emails', { p_group_id: groupId, p_results: results });
  if (rec.error) console.error('record failed', rec.error.code);
  const sent = results.filter((r) => r.status !== 'failed').length;
  console.log(JSON.stringify({ event: 'jury_invite', mode, group_no: p.group_no, sent, failed: results.length - sent }));
  return json({ mode, sent, failed: results.length - sent, members: results.length });
});
