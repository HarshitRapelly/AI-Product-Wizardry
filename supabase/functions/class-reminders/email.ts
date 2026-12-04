/**
 * Class reminder email: subject and HTML for one student and one class, and the admin summary sent after
 * each live run (no Deno or Node APIs, so the unit tests in tests/classReminderEmail.test.ts can import it).
 * Every value from the database is escaped.
 */

export type ReminderKind = '48h' | '24h' | '2h';

export interface ReminderClass {
  /** cohort_events.title, e.g. "Class 2 · Module 1: Who is a PM — and who isn't · Mindset of a PM" */
  title: string;
  startAt: string;
  endAt: string | null;
  location: string | null;
}

export interface BuiltEmail { subject: string; html: string }

const TZ = 'Asia/Kolkata';

/** "Class 2 · Module 1: A · B" → { label: "Class 2 · Module 1", topics: ["A", "B"] } */
export function splitTitle(title: string): { label: string; topics: string[] } {
  const i = title.indexOf(': ');
  if (i <= 0) return { label: title.trim(), topics: [] };
  return { label: title.slice(0, i).trim(), topics: title.slice(i + 2).split(' · ').map((t) => t.trim()).filter(Boolean) };
}

export const escapeHtml = (s: string): string =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

/** "Priya Sharma" → "Priya"; empty → "there" */
export const firstName = (fullName: string | null | undefined): string => (fullName ?? '').trim().split(/\s+/)[0] || 'there';

const day = (iso: string) => new Date(iso).toLocaleDateString('en-GB', { timeZone: TZ, weekday: 'short', day: 'numeric', month: 'short' });
const longDay = (iso: string) => new Date(iso).toLocaleDateString('en-GB', { timeZone: TZ, weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
const time = (iso: string) => new Date(iso).toLocaleTimeString('en-US', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });

/** Calendar days (IST) from the moment the email is sent to the class day: 0 today, 1 tomorrow, … */
export function daysUntil(classStartAt: string, now: Date): number {
  const key = (d: Date) => d.toLocaleDateString('en-CA', { timeZone: TZ }); // YYYY-MM-DD in IST
  const utc = (k: string) => { const [y, m, dd] = k.split('-').map(Number); return Date.UTC(y, m - 1, dd); };
  return Math.round((utc(key(new Date(classStartAt))) - utc(key(now))) / 86_400_000);
}

/** "is today at 4:40 PM" / "is tomorrow" / "is in 2 days" / "is on Friday, 4 December": from the real dates, not the reminder kind. */
function leadOf(cls: ReminderClass, now: Date): string {
  const n = daysUntil(cls.startAt, now);
  if (n <= 0) return `is today at ${time(cls.startAt)}`;
  if (n === 1) return 'is tomorrow';
  if (n === 2) return 'is in 2 days';
  return `is on ${new Date(cls.startAt).toLocaleDateString('en-GB', { timeZone: TZ, weekday: 'long', day: 'numeric', month: 'long' })}`;
}

/**
 * Subject from the real dates in IST (a reminder can be sent late in its window, e.g. to someone who just became
 * eligible, so the kind alone cannot say "today" or "tomorrow"). The kind is kept for callers and the summary.
 */
export function subjectOf(_kind: ReminderKind, cls: ReminderClass, now: Date = new Date()): string {
  const { label } = splitTitle(cls.title);
  const n = daysUntil(cls.startAt, now);
  if (n <= 0) return `Today at ${time(cls.startAt)}: ${label}`;
  if (n === 1) return `Tomorrow at ${time(cls.startAt)}: ${label}`;
  if (n === 2) return `In 2 days: ${label} · ${day(cls.startAt)}, ${time(cls.startAt)}`;
  return `On ${day(cls.startAt)}, ${time(cls.startAt)}: ${label}`;
}

/**
 * @param applicant true for a person whose application is pending or approved and who has not registered yet:
 *   no calendar button (they cannot sign in to it yet) and a footer that says why they get the email.
 */
export function buildEmail(kind: ReminderKind, cls: ReminderClass, fullName: string | null, siteUrl: string, applicant = false,
  now: Date = new Date()): BuiltEmail {
  const { label, topics } = splitTitle(cls.title);
  const when = `${longDay(cls.startAt)}, ${time(cls.startAt)}${cls.endAt ? ` – ${time(cls.endAt)}` : ''} IST`;
  const calendar = `${siteUrl.replace(/\/+$/, '')}/offline/calendar`;
  const e = escapeHtml;
  const topicRows = topics.map((t) => `<li style="margin:0 0 4px">${e(t)}</li>`).join('');
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(subjectOf(kind, cls, now))}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 14px;font-size:15px">Hi ${e(firstName(fullName))},</p>
          <p style="margin:0 0 18px;font-size:15px">Your next class <b>${e(leadOf(cls, now))}</b>.</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px">
            <tr><td style="padding:16px 18px">
              <p style="margin:0 0 6px;font-size:17px;font-weight:bold;color:#0f2f2c">${e(label)}</p>
              ${topicRows ? `<ul style="margin:0 0 10px;padding-left:18px;font-size:14px;color:#33413f">${topicRows}</ul>` : ''}
              <p style="margin:0;font-size:14px;color:#33413f"><b>When:</b> ${e(when)}</p>
              <p style="margin:4px 0 0;font-size:14px;color:#33413f"><b>Where:</b> ${e(cls.location || 'In person')}</p>
            </td></tr>
          </table>
          ${applicant ? '' : `<p style="margin:22px 0 0"><a href="${e(calendar)}" style="display:inline-block;background:#0f2f2c;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Open your calendar</a></p>`}
          <p style="margin:22px 0 0;font-size:13px;color:#5f6b69">Please be on time. If you can't make it, just reply to this email.</p>
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">${applicant
          ? 'You are receiving this because you applied to join the AI Product Wizardry offline batch.'
          : 'You are receiving this because you are registered for the AI Product Wizardry offline batch.'}</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  return { subject: subjectOf(kind, cls, now), html };
}

/** "Name <a@b.c>" or "a@b.c" → Brevo address; anything else → null. */
export function parseAddress(s: string): { name?: string; email: string } | null {
  const m = /^\s*(.*?)\s*<\s*([^<>\s@]+@[^<>\s@]+\.[^<>\s@]+)\s*>\s*$/.exec(s);
  if (m) return m[1] ? { name: m[1].replace(/^"|"$/g, ''), email: m[2] } : { email: m[2] };
  const t = s.trim();
  return /^[^<>\s@]+@[^<>\s@]+\.[^<>\s@]+$/.test(t) ? { email: t } : null;
}

/** "a@b.c, Name <d@e.f>; g@h.i" → the valid addresses, each once (case-insensitive). */
export function parseAddressList(s: string): { name?: string; email: string }[] {
  const seen = new Set<string>();
  return s.split(/[,;]/).map(parseAddress).filter((a): a is { name?: string; email: string } => {
    if (!a || seen.has(a.email.toLowerCase())) return false;
    seen.add(a.email.toLowerCase());
    return true;
  });
}

/** Admin summary: one row per class and reminder sent in one run. */
export interface SummaryGroup { title: string; startAt: string; kind: ReminderKind; sent: number; failed: number }

const BEFORE: Record<ReminderKind, string> = { '48h': '2 days before', '24h': '1 day before', '2h': 'on the day' };

/** Groups the reminders of one run by class and reminder; ok[i] is whether rows[i] was accepted by Brevo. */
export function summariseRun(rows: { kind: ReminderKind; title: string; class_start_at: string }[], ok: boolean[]): SummaryGroup[] {
  const groups = new Map<string, SummaryGroup>();
  rows.forEach((r, i) => {
    const key = `${r.class_start_at}|${r.title}|${r.kind}`;
    const g = groups.get(key) ?? { title: r.title, startAt: r.class_start_at, kind: r.kind, sent: 0, failed: 0 };
    if (ok[i]) g.sent++; else g.failed++;
    groups.set(key, g);
  });
  return [...groups.values()].sort((a, b) => a.startAt.localeCompare(b.startAt) || a.kind.localeCompare(b.kind));
}

const students = (n: number) => `${n} ${n === 1 ? 'student' : 'students'}`;

/** One email to the admins after a run: what went out, to how many students, and what failed. Counts only, no addresses. */
export function buildSummaryEmail(groups: SummaryGroup[]): BuiltEmail {
  const sent = groups.reduce((n, g) => n + g.sent, 0);
  const failed = groups.reduce((n, g) => n + g.failed, 0);
  const e = escapeHtml;
  const first = groups[0];
  const subject = groups.length === 1
    ? `Reminder sent: ${splitTitle(first.title).label} · ${BEFORE[first.kind]} · ${students(first.sent)}${first.failed ? `, ${first.failed} failed` : ''}`
    : `Reminders sent: ${groups.length} classes · ${students(sent)}${failed ? `, ${failed} failed` : ''}`;
  const rows = groups.map((g) => `<tr>
                <td style="padding:10px 12px;border-top:1px solid #eee6d8;font-size:14px"><b>${e(splitTitle(g.title).label)}</b><br><span style="color:#5f6b69;font-size:13px">${e(`${day(g.startAt)}, ${time(g.startAt)} IST`)}</span></td>
                <td style="padding:10px 12px;border-top:1px solid #eee6d8;font-size:14px">${e(BEFORE[g.kind])}</td>
                <td style="padding:10px 12px;border-top:1px solid #eee6d8;font-size:14px;text-align:right">${g.sent}</td>
                <td style="padding:10px 12px;border-top:1px solid #eee6d8;font-size:14px;text-align:right;${g.failed ? 'color:#b3261e;font-weight:bold' : ''}">${g.failed}</td>
              </tr>`).join('');
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(subject)}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry · Admin</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 16px;font-size:15px">Class reminder emails just went out to <b>${e(students(sent))}</b>${failed ? `, and <b style="color:#b3261e">${failed} failed</b>` : ''}.</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px">
            <tr>
              <th align="left" style="padding:10px 12px;font-size:12px;color:#5f6b69;text-transform:uppercase;letter-spacing:.4px">Class</th>
              <th align="left" style="padding:10px 12px;font-size:12px;color:#5f6b69;text-transform:uppercase;letter-spacing:.4px">Reminder</th>
              <th align="right" style="padding:10px 12px;font-size:12px;color:#5f6b69;text-transform:uppercase;letter-spacing:.4px">Sent</th>
              <th align="right" style="padding:10px 12px;font-size:12px;color:#5f6b69;text-transform:uppercase;letter-spacing:.4px">Failed</th>
            </tr>${rows}
          </table>
          ${failed ? '<p style="margin:16px 0 0;font-size:13px;color:#33413f">Failed reminders are tried again automatically every 5 minutes, up to 3 times, while the reminder is still due. A new summary is sent after each try.</p>' : ''}
          <p style="margin:16px 0 0;font-size:13px;color:#5f6b69">Students who register later still get the reminder that is due, within 5 minutes; you get a short summary for those too. Delivery and opens: Brevo → Transactional → Logs, tag <i>class-reminder</i>.</p>
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">Sent to the programme admins only. Student email addresses are never included.</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  return { subject, html };
}
