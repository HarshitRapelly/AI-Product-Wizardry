/**
 * Class reminder email: subject and HTML for one student and one class (no Deno or Node APIs, so the
 * unit tests in tests/classReminderEmail.test.ts can import it). Every value from the database is escaped.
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

const LEAD: Record<ReminderKind, string> = { '48h': 'is in 2 days', '24h': 'is tomorrow', '2h': 'starts in 2 hours' };

export function subjectOf(kind: ReminderKind, cls: ReminderClass): string {
  const { label } = splitTitle(cls.title);
  if (kind === '2h') return `Starting at ${time(cls.startAt)} today: ${label}`;
  if (kind === '24h') return `Tomorrow at ${time(cls.startAt)}: ${label}`;
  return `In 2 days: ${label} · ${day(cls.startAt)}, ${time(cls.startAt)}`;
}

export function buildEmail(kind: ReminderKind, cls: ReminderClass, fullName: string | null, siteUrl: string): BuiltEmail {
  const { label, topics } = splitTitle(cls.title);
  const when = `${longDay(cls.startAt)}, ${time(cls.startAt)}${cls.endAt ? ` – ${time(cls.endAt)}` : ''} IST`;
  const calendar = `${siteUrl.replace(/\/+$/, '')}/offline/calendar`;
  const e = escapeHtml;
  const topicRows = topics.map((t) => `<li style="margin:0 0 4px">${e(t)}</li>`).join('');
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(subjectOf(kind, cls))}</title></head>
<body style="margin:0;padding:0;background:#f4efe6;font-family:Arial,Helvetica,sans-serif;color:#1f2d2b">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4efe6;padding:24px 12px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e6dfd2">
        <tr><td style="background:#0f2f2c;padding:18px 24px;color:#f4efe6;font-size:15px;font-weight:bold;letter-spacing:.3px">AI Product Wizardry</td></tr>
        <tr><td style="padding:24px">
          <p style="margin:0 0 14px;font-size:15px">Hi ${e(firstName(fullName))},</p>
          <p style="margin:0 0 18px;font-size:15px">Your next class <b>${e(LEAD[kind])}</b>.</p>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f7f3ec;border-radius:10px">
            <tr><td style="padding:16px 18px">
              <p style="margin:0 0 6px;font-size:17px;font-weight:bold;color:#0f2f2c">${e(label)}</p>
              ${topicRows ? `<ul style="margin:0 0 10px;padding-left:18px;font-size:14px;color:#33413f">${topicRows}</ul>` : ''}
              <p style="margin:0;font-size:14px;color:#33413f"><b>When:</b> ${e(when)}</p>
              <p style="margin:4px 0 0;font-size:14px;color:#33413f"><b>Where:</b> ${e(cls.location || 'In person')}</p>
            </td></tr>
          </table>
          <p style="margin:22px 0 0"><a href="${e(calendar)}" style="display:inline-block;background:#0f2f2c;color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:999px;font-size:14px;font-weight:bold">Open your calendar</a></p>
          <p style="margin:22px 0 0;font-size:13px;color:#5f6b69">Please be on time. If you can't make it, just reply to this email.</p>
        </td></tr>
        <tr><td style="padding:14px 24px;border-top:1px solid #eee6d8;font-size:12px;color:#7a8583">You are receiving this because you are registered for the AI Product Wizardry offline batch.</td></tr>
      </table>
    </td></tr>
  </table>
</body></html>`;
  return { subject: subjectOf(kind, cls), html };
}
