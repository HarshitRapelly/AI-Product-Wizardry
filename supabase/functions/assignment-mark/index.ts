/**
 * Edge Function "assignment-mark" — marks submitted assignments (Part A) with Google Gemini (migration
 * 20261210004800). Marking is by AI only; admins never mark. Results stay hidden from students until an admin
 * releases them (public.admin_set_assignment_marks_release).
 *
 * Deploy (the scheduler calls it with a shared secret, not a user session, so JWT verification is done here):
 *   npx supabase functions deploy assignment-mark --project-ref <ref> --use-api --no-verify-jwt
 * Secrets (Edge Function secrets, never in the website):
 *   GEMINI_API_KEY               the Gemini API key. Without it nothing is marked; submissions wait in the queue.
 *   GEMINI_MODEL                 optional, default in marking.ts (DEFAULT_MODEL)
 *   ASSIGNMENT_MARK_CRON_SECRET  shared secret; the same value is in Vault as assignment_marking_secret
 *   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (provided by Supabase)
 * Set GEMINI_API_KEY from the project's .env with: npm run gemini:key -- <staging|production>
 *
 * Requests (POST JSON):
 *   scheduler  header x-marking-secret, {"mode":"queue"}       marks up to 3 due submissions (in the background)
 *   any user   {"mode":"mine"}                                  marks the caller's own due submission (background)
 *   admin      {"mode":"queue"}                                 same as the scheduler
 *   admin      {"mode":"status"}                                {configured, model, prompt_version} — never the key
 *   admin      {"mode":"preview","upload_id":"…"}               marks the admin's OWN upload now (student-view test)
 * Logs contain no answers, names or ids — only outcome codes.
 */
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { allowedMarks, buildPrompt, callGemini, DEFAULT_MODEL, PROMPT_VERSION, validModel, type Job } from './marking.ts';

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const QUEUE_BATCH = 3;
const BUDGET_MS = 110_000;

function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

function background(p: Promise<unknown>) {
  const guarded = p.catch((e) => console.error('background failed', String((e as Error)?.name ?? 'error')));
  if (typeof EdgeRuntime !== 'undefined' && EdgeRuntime?.waitUntil) EdgeRuntime.waitUntil(guarded);
  return guarded;
}

async function record(db: SupabaseClient, uploadId: string, model: string, outcome: Awaited<ReturnType<typeof callGemini>>) {
  const { data, error } = await db.rpc('assignment_ai_record', {
    p_upload: uploadId,
    p_result: outcome.ok ? outcome.result : null,
    p_error: outcome.ok ? null : outcome.error,
    p_retry_seconds: outcome.ok ? null : outcome.retrySeconds,
    p_model: model,
    p_prompt_version: PROMPT_VERSION,
    p_input_tokens: outcome.ok ? outcome.usage.input : null,
    p_output_tokens: outcome.ok ? outcome.usage.output : null,
  });
  if (error) console.error('record failed', error.code ?? 'error');
  return (data as { status?: string } | null)?.status ?? 'unknown';
}

async function markOne(db: SupabaseClient, job: Job, apiKey: string, model: string) {
  const prompt = buildPrompt(job);
  const outcome = prompt.ok
    ? await callGemini({ fetch, apiKey, model, system: prompt.system, user: prompt.user, levels: allowedMarks(job), assignmentId: job.assignment.id })
    : { ok: false as const, error: prompt.error, retrySeconds: 600 };
  const status = await record(db, job.upload_id, model, outcome);
  console.log(JSON.stringify({ event: 'ai_mark', purpose: job.purpose, attempt: job.attempt, ok: outcome.ok, error: outcome.ok ? null : outcome.error, status }));
  return { status, error: outcome.ok ? null : outcome.error, wait: !outcome.ok && outcome.error.startsWith('wait_') };
}

/** Claims due rows and marks them one after another; stops early (giving the rest back) on a "wait_" error. */
async function processQueue(db: SupabaseClient, apiKey: string, model: string, limit: number, user: string | null) {
  const t0 = Date.now();
  const { data, error } = await db.rpc('assignment_ai_claim', { p_limit: limit, p_upload: null, p_user: user });
  if (error) { console.error('claim failed', error.code ?? 'error'); return; }
  let stop = false;
  for (const job of (data ?? []) as Job[]) {
    if (stop || Date.now() - t0 > BUDGET_MS) {
      await record(db, job.upload_id, model, { ok: false, error: 'wait_deferred', retrySeconds: 30 });
      continue;
    }
    const r = await markOne(db, job, apiKey, model);
    if (r.wait) stop = true;
  }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const mode = typeof body?.mode === 'string' ? body.mode : '';
  const apiKey = env('GEMINI_API_KEY');
  const model = validModel(env('GEMINI_MODEL')) ?? DEFAULT_MODEL;

  // Scheduler (pg_cron → private.assignment_marking_kick → here).
  const cron = req.headers.get('x-marking-secret');
  if (cron !== null) {
    if (!sameSecret(cron, env('ASSIGNMENT_MARK_CRON_SECRET'))) return json({ error: 'unauthorized' }, 401);
    if (!apiKey) return json({ configured: false });
    background(processQueue(db, apiKey, model, QUEUE_BATCH, null));
    return json({ started: true }, 202);
  }

  // Signed-in users.
  const jwt = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!jwt) return json({ error: 'unauthorized' }, 401);
  const { data: who, error: whoErr } = await db.auth.getUser(jwt);
  if (whoErr || !who?.user) return json({ error: 'unauthorized' }, 401);
  const uid = who.user.id;
  const { data: adminFlag } = await db.rpc('assignment_ai_is_admin', { p_user: uid });
  const isAdmin = adminFlag === true;

  switch (mode) {
    case 'status':
      if (!isAdmin) return json({ error: 'forbidden' }, 403);
      return json({ configured: !!apiKey, model, prompt_version: PROMPT_VERSION });

    case 'queue':
      if (!isAdmin) return json({ error: 'forbidden' }, 403);
      if (!apiKey) return json({ configured: false });
      background(processQueue(db, apiKey, model, QUEUE_BATCH, null));
      return json({ configured: true, started: true }, 202);

    case 'mine':
      if (!apiKey) return json({ configured: false });
      background(processQueue(db, apiKey, model, 1, uid));
      return json({ configured: true, started: true }, 202);

    case 'preview': {
      if (!isAdmin) return json({ error: 'forbidden' }, 403);
      const uploadId = typeof body?.upload_id === 'string' && UUID.test(body.upload_id) ? body.upload_id : '';
      if (!uploadId) return json({ error: 'invalid_request' }, 400);
      if (!apiKey) return json({ configured: false });
      const { data: req1, error: reqErr } = await db.rpc('assignment_ai_request_preview', { p_user: uid, p_upload: uploadId });
      if (reqErr) return json({ error: 'database' }, 500);
      if (!(req1 as { ok?: boolean })?.ok) return json({ error: 'not_allowed', reason: (req1 as { reason?: string })?.reason ?? 'unknown' }, 403);
      const { data: jobs, error: claimErr } = await db.rpc('assignment_ai_claim', { p_limit: 1, p_upload: uploadId, p_user: uid });
      if (claimErr) return json({ error: 'database' }, 500);
      const job = ((jobs ?? []) as Job[])[0];
      if (!job) return json({ error: 'busy' }, 409);
      const r = await markOne(db, job, apiKey, model);
      return json({ configured: true, status: r.status, error: r.error });
    }

    default:
      return json({ error: 'invalid_request' }, 400);
  }
});
