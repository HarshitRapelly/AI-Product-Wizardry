/**
 * Edge Function "attendance-sync" — receives the attendance grid from the team's Google Sheet
 * (script scripts/attendance/AttendanceSync.gs: "Attendance → Sync to website" button + nightly trigger) and saves it
 * with public.attendance_sync() (migration 20261219006800). Returns the sync report (counts, used / skipped class
 * dates, roll numbers that could not be matched). No names or emails are returned.
 *
 * Deploy (no Docker needed; the caller is checked with a shared secret, not a user JWT):
 *   npx supabase functions deploy attendance-sync --project-ref <ref> --use-api --no-verify-jwt
 *
 * Secrets (Supabase dashboard → Edge Functions → Secrets):
 *   ATTENDANCE_SYNC_KEY   shared secret; the same value goes into the sheet's Script properties (never into the sheet)
 * SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
 *
 * Request: POST, header "x-attendance-key: <secret>", JSON body
 *   {"trigger": "button" | "nightly", "classes": [{"date": "YYYY-MM-DD", "code": "..."}],
 *    "rows": [{"roll": "...", "marks": {"YYYY-MM-DD": "Present" | "Absent"}}]}
 */
import { createClient } from 'npm:@supabase/supabase-js@2';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const MAX_BODY = 512 * 1024;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  const key = env('ATTENDANCE_SYNC_KEY');
  if (key.length < 24 || !sameSecret(req.headers.get('x-attendance-key') ?? '', key)) return json({ error: 'unauthorized' }, 401);

  const text = await req.text();
  if (text.length > MAX_BODY) return json({ error: 'too_large' }, 413);
  let body: unknown;
  try { body = JSON.parse(text); } catch { return json({ error: 'invalid_json' }, 400); }
  const b = body as { trigger?: unknown; classes?: unknown; rows?: unknown };
  if (!b || !Array.isArray(b.classes) || !Array.isArray(b.rows)) return json({ error: 'invalid_payload' }, 400);

  const payload = {
    trigger: b.trigger === 'nightly' ? 'nightly' : 'button',
    classes: b.classes,
    rows: b.rows,
  };
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });
  const { data, error } = await db.rpc('attendance_sync', { p_payload: payload });
  if (error) {
    console.error('attendance_sync failed', error.code, error.message);
    return json({ error: 'sync_failed', detail: error.code === '22023' ? error.message : 'database error' }, error.code === '22023' ? 400 : 500);
  }
  return json({ ok: true, report: data });
});
