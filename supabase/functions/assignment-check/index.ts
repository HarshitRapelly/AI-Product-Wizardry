/**
 * Edge Function "assignment-check" — reads a student's uploaded assignment (a Word .docx file) and records what it
 * found (migrations 20261210004100 + 20261210004300). The Assignments page calls it right after the upload, with the
 * student's session.
 *
 * Deploy (no Docker needed; JWT verification stays ON, so only signed-in users reach it):
 *   npx supabase functions deploy assignment-check --project-ref <ref> --use-api
 * Uses SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (provided by Supabase). No other secrets.
 *
 * Request   POST {"assignment_id": "m1-assignment", "path": "<user id>/m1-assignment/upload-01.docx",
 *                 "file_name": "<the student's own file name>"}
 *           ("product_type": "existing" | "own_idea" is still read if sent, but the website no longer asks for it.)
 * Response  {"upload_id", "submittable", "checks": [{id, status, title, message}], "summary": {...}}
 *
 * The database decides whether the student may use this file now (public.assignment_check_context: own file, module
 * open, before the deadline, not yet submitted) and saves the result (public.assignment_record_upload). The checks
 * themselves are in pipeline.ts. Responses never contain other students' data; logs contain no file content.
 */
import { createClient } from 'npm:@supabase/supabase-js@2';
import mammoth from 'npm:mammoth@1.13.1';
import { checkUpload } from './pipeline.ts';
import type { ExtractedAnswer, TemplateSpec } from './extract.ts';
import type { CheckConfig } from './checks.ts';
import type { MammothLike } from './docx.ts';

const env = (k: string) => (Deno.env.get(k) ?? '').trim();
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'content-type': 'application/json' } });

/** What is kept of the extracted answer (the database refuses more than ~1 MB). */
const MAX_TEXT = 60_000;

const hex = (buf: ArrayBuffer) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');

function forStorage(x: ExtractedAnswer): ExtractedAnswer {
  const cut = (s: string) => (s.length > MAX_TEXT ? s.slice(0, MAX_TEXT) : s);
  const kept: ExtractedAnswer = {
    ...x,
    text: cut(x.text),
    table: {
      ...x.table,
      columns: Object.fromEntries(Object.entries(x.table.columns).map(([k, v]) => [k, cut(v)])),
      rows: x.table.rows ? x.table.rows.slice(0, 80).map((r) => r.map((c) => c.slice(0, 6000))) : null,
    },
    references: { ...x.references, text: cut(x.references.text), entries: x.references.entries.slice(0, 50) },
    links: x.links.slice(0, 50),
  };
  return JSON.stringify(kept).length < 900_000 ? kept : { ...kept, table: { ...kept.table, columns: {}, rows: null } };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const jwt = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!jwt) return json({ error: 'unauthorized' }, 401);
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: who, error: whoErr } = await db.auth.getUser(jwt);
  if (whoErr || !who?.user) return json({ error: 'unauthorized' }, 401);
  const uid = who.user.id;

  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const assignmentId = typeof body?.assignment_id === 'string' ? body.assignment_id : '';
  const path = typeof body?.path === 'string' ? body.path : '';
  const fileName = (typeof body?.file_name === 'string' ? body.file_name : '').slice(0, 255) || 'answer.docx';
  const productType = body?.product_type === 'existing' || body?.product_type === 'own_idea' ? body.product_type : null;
  if (!assignmentId || !path) return json({ error: 'invalid_request' }, 400);

  const { data: ctx, error: ctxErr } = await db.rpc('assignment_check_context', {
    p_user: uid, p_assignment: assignmentId, p_path: path,
  });
  if (ctxErr) {
    console.error('context failed', ctxErr.code);
    return json({ error: 'database' }, 500);
  }
  if (!ctx?.ok) return json({ error: 'not_allowed', reason: ctx?.reason ?? 'unknown' }, 403);
  // Students are no longer asked which kind of product they chose (decided 10 Dec 2026): product_type is optional and
  // never required, whatever the assignment's file rules say.
  const fileRules = (ctx.file_rules ?? {}) as { max_bytes?: number; name_pattern?: string; suggested_name?: string };

  const { data: blob, error: dlErr } = await db.storage.from('assignment-files').download(path);
  if (dlErr || !blob) return json({ error: 'file_missing' }, 404);
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const sha256 = hex(await crypto.subtle.digest('SHA-256', bytes));

  const template = (ctx.template ?? {}) as Partial<TemplateSpec> & { table?: { columns?: { key: string; label: string }[] } | null };
  let result;
  try {
    result = await checkUpload({
      bytes, fileName, productType, fileRules,
      template: {
        fields: template.fields ?? [],
        table: template.table?.columns?.length ? { columns: template.table.columns } : null,
        references: template.references ?? null,
      },
      checks: (ctx.checks ?? []) as CheckConfig[],
    }, mammoth as unknown as MammothLike);
  } catch (e) {
    console.error('check failed', String((e as Error)?.name ?? 'error'));
    return json({ error: 'check_failed' }, 500);
  }

  const { data: uploadId, error: recErr } = await db.rpc('assignment_record_upload', {
    p_user: uid, p_assignment: assignmentId, p_path: path, p_file_name: fileName, p_size: bytes.length, p_sha256: sha256,
    p_product_type: productType, p_pages: null, p_words: result.extracted?.words ?? null,
    p_extracted: result.extracted ? forStorage(result.extracted) : null, p_checks: result.checks, p_blocking_ok: result.submittable,
  });
  if (recErr) {
    const reason = /upload_not_allowed: (\w+)/.exec(recErr.message)?.[1] ?? 'database';
    console.error('record failed', reason);
    return json({ error: 'not_allowed', reason }, reason === 'database' ? 500 : 403);
  }

  return json({
    upload_id: uploadId,
    submittable: result.submittable,
    checks: result.checks,
    summary: {
      words: result.extracted?.words ?? null,
      product_name: result.extracted?.fields.product_name ?? null,
      stages: result.extracted?.table.rows ? result.extracted.table.rows.length : null,
    },
  });
});
