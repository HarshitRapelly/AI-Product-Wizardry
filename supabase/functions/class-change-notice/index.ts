/**
 * Edge Function "class-change-notice" — emails a class-schedule change (a cancelled class and the new dates), in the
 * look of the class reminder emails.
 *
 * Recipients are never taken from the request:
 *   "sample" (default)  the addresses in the NOTICE_SAMPLE_TO secret only, subject prefixed "[Sample]"
 *   "count"             how many people "all" would email (nothing is sent)
 *   "all"               everyone the class reminders email for an offline class (public.class_notice_recipients),
 *                       one email each (nobody sees other addresses); needs "confirm": "SEND TO ALL STUDENTS"
 *
 * Deploy (the caller uses a shared secret, not a user session):
 *   npx supabase functions deploy class-change-notice --project-ref <ref> --use-api --no-verify-jwt
 * Secrets: NOTICE_SECRET (header x-notice-secret), NOTICE_SAMPLE_TO, and the reminder emails' Brevo settings
 *   BREVO_API_KEY, REMINDER_SENDER, REMINDER_REPLY_TO (optional), REMINDER_SITE_URL (optional).
 *
 * Request POST {"subject", "heading", "intro", "changes": [{"title", "when", "note"?}], "closing"?}
 * Response {"sent": n, "message_id"} — never the addresses.
 */
import { createClient } from 'npm:@supabase/supabase-js@2';
import { escapeHtml, parseAddress } from '../class-reminders/email.ts';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

const str = (v: unknown, max: number) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

interface Change { title: string; when: string; note: string }

function build(n: { subject: string; heading: string; intro: string; changes: Change[]; closing: string }, site: string) {
  const e = escapeHtml;
  const rows = n.changes.map((c) => `
            <tr><td style="padding:12px 16px;border-top:1px solid #ebe4d6">
              <p style="margin:0 0 4px;font-size:15px;font-weight:bold;color:#0f2f2c">${e(c.title)}</p>
              <p style="margin:0;font-size:14px;color:#33413f"><b>New date:</b> ${e(c.when)}</p>
              ${c.note ? `<p style="margin:4px 0 0;font-size:13px;color:#7a8583">${e(c.note)}</p>` : ''}
            </td></tr>`).join('');
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(n.subject)}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 10px;font-size:19px;font-weight:bold;color:#b3471b">${e(n.heading)}</p>
          <p style="margin:0 0 18px;font-size:15px;line-height:1.5">${e(n.intro)}</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px">
            <tr><td style="padding:12px 16px 4px;font-size:12px;font-weight:bold;letter-spacing:.08em;text-transform:uppercase;color:#7a8583">Updated schedule</td></tr>
            ${rows}
          </table>
          <p style="margin:22px 0 0"><a href="${e(site)}/offline/calendar" style="display:inline-block;background:#0f2f2c;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Open your calendar</a></p>
          ${n.closing ? `<p style="margin:22px 0 0;font-size:13px;color:#5f6b69">${e(n.closing)}</p>` : ''}
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">You are receiving this because you are registered for the AI Product Wizardry offline batch.</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  const text = [n.heading, '', n.intro, '', 'Updated schedule:',
    ...n.changes.map((c) => `- ${c.title}: ${c.when}${c.note ? ` (${c.note})` : ''}`), '',
    `Your calendar: ${site}/offline/calendar`, n.closing ? `\n${n.closing}` : ''].join('\n');
  return { html, text };
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!sameSecret(req.headers.get('x-notice-secret') ?? '', env('NOTICE_SECRET'))) return json({ error: 'unauthorized' }, 401);

  const b = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const mode = b?.mode === 'all' ? 'all' : b?.mode === 'count' ? 'count' : 'sample';
  const sender = parseAddress(env('REMINDER_SENDER'));
  const replyTo = parseAddress(env('REMINDER_REPLY_TO'));
  if (!sender || !env('BREVO_API_KEY')) return json({ error: 'not_configured' }, 500);

  let to: { email: string }[] = [];
  if (mode === 'sample') {
    to = env('NOTICE_SAMPLE_TO').split(',').map((s) => parseAddress(s)).filter((a): a is { name?: string; email: string } => !!a).slice(0, 5);
    if (!to.length) return json({ error: 'not_configured' }, 500);
  } else {
    const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });
    const { data, error } = await db.rpc('class_notice_recipients', { p_learning_mode: 'offline' });
    if (error) return json({ error: 'database' }, 500);
    to = ((data ?? []) as { email: string }[]).map((r) => parseAddress(r.email)).filter((a): a is { email: string } => !!a);
    if (mode === 'count') return json({ mode, recipients: to.length });
    if (b?.confirm !== 'SEND TO ALL STUDENTS') return json({ error: 'confirm_required' }, 400);
    if (!to.length) return json({ error: 'no_recipients' }, 400);
  }
  const changes: Change[] = (Array.isArray(b?.changes) ? b!.changes : []).slice(0, 10)
    .map((c) => (c && typeof c === 'object' ? c : {}) as Record<string, unknown>)
    .map((c) => ({ title: str(c.title, 200), when: str(c.when, 120), note: str(c.note, 200) }))
    .filter((c) => c.title && c.when);
  const n = {
    subject: `${mode === 'sample' ? '[Sample] ' : ''}${str(b?.subject, 150)}`,
    heading: str(b?.heading, 120),
    intro: str(b?.intro, 1000),
    changes,
    closing: str(b?.closing, 500),
  };
  if (!str(b?.subject, 150) || !n.heading || !n.intro || !changes.length) return json({ error: 'invalid_request' }, 400);

  const { html, text } = build(n, (env('REMINDER_SITE_URL') || 'https://aiproductwizardry.com').replace(/\/+$/, ''));
  // One email per person (message versions): nobody sees anyone else's address. Batches of 100.
  let sent = 0;
  const failures: string[] = [];
  for (let i = 0; i < to.length; i += 100) {
    const batch = to.slice(i, i + 100);
    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: { 'api-key': env('BREVO_API_KEY'), 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({
        sender, ...(replyTo ? { replyTo } : {}), subject: n.subject, htmlContent: html, textContent: text,
        tags: ['class-change-notice', mode],
        messageVersions: batch.map((r) => ({ to: [{ email: r.email }] })),
      }),
    });
    const out = await res.json().catch(() => ({})) as { message?: string };
    if (res.ok) sent += batch.length; else failures.push(`HTTP ${res.status}: ${String(out?.message ?? '').slice(0, 150)}`);
  }
  console.log(JSON.stringify({ event: 'class_change_notice', mode, sent, failed_batches: failures.length }));
  return json({ mode, sent, recipients: to.length, failures }, failures.length ? 502 : 200);
});
