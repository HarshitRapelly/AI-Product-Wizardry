/**
 * Edge Function "assignment-announcement" — the scheduled emails about an assignment deadline and the jury
 * presentation (migration 20261219006700), in the look of the class reminder emails.
 *
 * Recipients are never taken from the request:
 *   "sample" {key}   that day's email to the ANNOUNCE_SAMPLE_TO address(es) only, subject prefixed "[Sample]"
 *   "count"          how many students the scheduled emails go to (nothing is sent)
 *   "due"            (the every-minute scheduler) claims the next due email and sends it to every registered student,
 *                    one email each (nobody sees other addresses). A claimed email is never sent again.
 *
 * Deploy (the caller uses a shared secret, not a user session):
 *   npx supabase functions deploy assignment-announcement --project-ref <ref> --use-api --no-verify-jwt
 * Secrets: ANNOUNCE_SECRET (header x-announce-secret; Vault announcement_secret holds the same value once sending is
 *   switched on), ANNOUNCE_SAMPLE_TO, and the reminder emails' Brevo settings BREVO_API_KEY, REMINDER_SENDER,
 *   REMINDER_REPLY_TO (optional), REMINDER_SITE_URL (optional). Set up with scripts/assignment-announcement.mjs.
 *
 * Response {"mode", "sent", "recipients", "failures"} — never the addresses.
 */
import { createClient } from 'npm:@supabase/supabase-js@2';
import { escapeHtml, parseAddress } from '../class-reminders/email.ts';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
const TZ = 'Asia/Kolkata';

function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

interface Announcement { key: string; send_at: string; title: string; module_number: number; due_at: string | null }

/** YYYY-MM-DD in IST */
const dayKey = (d: Date) => d.toLocaleDateString('en-CA', { timeZone: TZ });
const utcOf = (k: string) => { const [y, m, dd] = k.split('-').map(Number); return Date.UTC(y, m - 1, dd); };

export function build(a: Announcement, site: string, sample: boolean) {
  const e = escapeHtml;
  // due_at is the exclusive end (midnight IST after the due day); the last minute is 11:59 PM of the due day.
  const last = new Date(new Date(a.due_at!).getTime() - 60_000);
  const dueDay = last.toLocaleDateString('en-GB', { timeZone: TZ, weekday: 'long', day: 'numeric', month: 'long' });
  const dueShort = last.toLocaleDateString('en-GB', { timeZone: TZ, weekday: 'short', day: 'numeric', month: 'short' });
  const dueTime = last.toLocaleTimeString('en-US', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });
  const daysLeft = Math.round((utcOf(dayKey(last)) - utcOf(dayKey(new Date(a.send_at)))) / 86_400_000);
  const left = daysLeft <= 0 ? 'is due today' : daysLeft === 1 ? 'is due tomorrow' : `is due in ${daysLeft} days`;
  const module = `Module ${a.module_number}`;
  const subject = `${sample ? '[Sample] ' : ''}${module} assignment ${left} (${dueShort}, ${dueTime} IST)`;
  const heading = `Your ${module} assignment ${left}`;
  const portal = `${site}/offline/assignments`;

  const submit = [
    'Open <b>Assignments</b> → <b>View assignment</b> to read the task and download the template.',
    'Write your answer in the template and upload it as a <b>Word file (.docx)</b>. PDFs, images and other formats can\'t be submitted.',
    'You can submit <b>only once</b>, so check your file before you press Submit.',
  ];
  const qualify = [
    `Submit your ${module} assignment, <b>and</b>`,
    `Complete <b>every lesson in ${module}</b>: all slide decks, reading materials and quizzes (and anything still pending in Module 0).`,
  ];
  const li = (items: string[], tag: 'ul' | 'ol') =>
    `<${tag} style="margin:0;padding-left:20px;font-size:14px;line-height:1.55;color:#33413f">${items.map((i) => `<li style="margin:0 0 6px">${i}</li>`).join('')}</${tag}>`;
  const box = (label: string, body: string) => `
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px;margin:0 0 14px">
            <tr><td style="padding:12px 16px 6px;font-size:12px;font-weight:bold;letter-spacing:.08em;text-transform:uppercase;color:#7a8583">${label}</td></tr>
            <tr><td style="padding:0 16px 10px">${body}</td></tr>
          </table>`;

  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(subject)}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 10px;font-size:19px;font-weight:bold;color:#b3471b">${e(heading)}</p>
          <p style="margin:0 0 16px;font-size:15px;line-height:1.5">Hi everyone,<br>The <b>${e(module)} assignment</b> (${e(a.title)}) is live on the portal under <b>Assignments</b>.</p>
          <p style="margin:0 0 18px;font-size:15px;line-height:1.5;background:#fbeee6;border-radius:10px;padding:12px 16px"><b>Deadline: ${e(dueDay)}, ${e(dueTime)} IST.</b><br>Submissions close automatically at the deadline, so please don't leave it to the last minute.</p>
          ${box('How to submit', li(submit, 'ul'))}
          ${box('To qualify for the jury presentation', li(qualify, 'ol'))}
          <p style="margin:4px 0 0;font-size:14px;line-height:1.55;color:#33413f">Once you've done both, you'll be added to the <b>waiting list for the jury presentation</b>. Jury groups, dates and timings will be shared with you soon.</p>
          <p style="margin:12px 0 0;font-size:14px;line-height:1.55;color:#33413f"><b>Note:</b> your assignment is <b>not complete</b> until you've presented at the jury. If any lesson or quiz is unfinished, you won't be put on the waiting list.</p>
          <p style="margin:22px 0 0"><a href="${e(portal)}" style="display:inline-block;background:#0f2f2c;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Open your assignment</a></p>
          <p style="margin:22px 0 0;font-size:13px;color:#5f6b69">If you face any issues with the portal or your submission, reply to this email or message us on the WhatsApp group before the deadline. All the best!</p>
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">You are receiving this because you are registered for the AI Product Wizardry offline batch.</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  const plain = (s: string) => s.replace(/<[^>]+>/g, '');
  const text = [heading, '', 'Hi everyone,', `The ${module} assignment (${a.title}) is live on the portal under Assignments.`, '',
    `Deadline: ${dueDay}, ${dueTime} IST. Submissions close automatically at the deadline, so please don't leave it to the last minute.`, '',
    'How to submit:', ...submit.map((s) => `- ${plain(s)}`), '',
    'To qualify for the jury presentation:', ...qualify.map((s, i) => `${i + 1}. ${plain(s)}`), '',
    'Once you\'ve done both, you\'ll be added to the waiting list for the jury presentation. Jury groups, dates and timings will be shared with you soon.',
    'Note: your assignment is not complete until you\'ve presented at the jury. If any lesson or quiz is unfinished, you won\'t be put on the waiting list.', '',
    `Open your assignment: ${portal}`, '',
    'If you face any issues with the portal or your submission, reply to this email or message us on the WhatsApp group before the deadline. All the best!'].join('\n');
  return { subject, html, text };
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!sameSecret(req.headers.get('x-announce-secret') ?? '', env('ANNOUNCE_SECRET'))) return json({ error: 'unauthorized' }, 401);

  const b = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const mode = b?.mode === 'due' ? 'due' : b?.mode === 'count' ? 'count' : 'sample';
  const sender = parseAddress(env('REMINDER_SENDER'));
  const replyTo = parseAddress(env('REMINDER_REPLY_TO'));
  if (!sender || !env('BREVO_API_KEY')) return json({ error: 'not_configured' }, 500);
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });

  const students = async () => {
    const { data, error } = await db.rpc('announcement_recipients');
    if (error) throw new Error('database');
    return ((data ?? []) as { email: string }[]).map((r) => parseAddress(r.email)).filter((a): a is { email: string } => !!a);
  };

  let a: Announcement | null = null;
  let to: { email: string }[] = [];
  try {
    if (mode === 'count') return json({ mode, recipients: (await students()).length });
    if (mode === 'sample') {
      const key = typeof b?.key === 'string' ? b.key : '';
      const { data, error } = await db.rpc('announcement_info', { p_key: key });
      if (error) return json({ error: 'database' }, 500);
      a = ((data ?? []) as Announcement[])[0] ?? null;
      if (!a) return json({ error: 'unknown_key' }, 400);
      to = env('ANNOUNCE_SAMPLE_TO').split(',').map((s) => parseAddress(s)).filter((x): x is { name?: string; email: string } => !!x).slice(0, 5);
      if (!to.length) return json({ error: 'not_configured' }, 500);
    } else {
      const { data, error } = await db.rpc('announcement_claim_due');
      if (error) return json({ error: 'database' }, 500);
      a = ((data ?? []) as Announcement[])[0] ?? null;
      if (!a) return json({ mode, sent: 0, recipients: 0, failures: [] });
      to = await students();
    }
  } catch {
    return json({ error: 'database' }, 500);
  }
  if (!a.due_at) {
    if (mode === 'due') await db.rpc('announcement_finish', { p_key: a.key, p_recipients: to.length, p_sent: 0, p_failed_batches: 0 });
    return json({ error: 'no_deadline' }, 400);
  }

  const { subject, html, text } = build(a, (env('REMINDER_SITE_URL') || 'https://aiproductwizardry.com').replace(/\/+$/, ''), mode === 'sample');
  // One email per person (message versions): nobody sees anyone else's address. Batches of 100.
  let sent = 0;
  const failures: string[] = [];
  for (let i = 0; i < to.length; i += 100) {
    const batch = to.slice(i, i + 100);
    try {
      const res = await fetch('https://api.brevo.com/v3/smtp/email', {
        method: 'POST',
        headers: { 'api-key': env('BREVO_API_KEY'), 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({
          sender, ...(replyTo ? { replyTo } : {}), subject, htmlContent: html, textContent: text,
          tags: ['assignment-announcement', mode, a.key],
          messageVersions: batch.map((r) => ({ to: [{ email: r.email }] })),
        }),
      });
      const out = await res.json().catch(() => ({})) as { message?: string };
      if (res.ok) sent += batch.length; else failures.push(`HTTP ${res.status}: ${String(out?.message ?? '').slice(0, 150)}`);
    } catch (err) {
      failures.push(`network: ${String(err).slice(0, 150)}`);
    }
  }
  if (mode === 'due') {
    await db.rpc('announcement_finish', { p_key: a.key, p_recipients: to.length, p_sent: sent, p_failed_batches: failures.length });
  }
  console.log(JSON.stringify({ event: 'assignment_announcement', mode, key: a.key, sent, recipients: to.length, failed_batches: failures.length }));
  return json({ mode, key: a.key, sent, recipients: to.length, failures }, failures.length ? 502 : 200);
});
