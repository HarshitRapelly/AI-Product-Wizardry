#!/usr/bin/env node
/**
 * One-time set-up of AI marking for an environment (after migration 20261210004800 and deploying the Edge Function
 * "assignment-mark"): creates a random shared secret and stores it
 *   - as the Edge Function secret ASSIGNMENT_MARK_CRON_SECRET, and
 *   - in Vault (assignment_marking_secret), with the function's URL (assignment_marking_url),
 * so the every-minute scheduler can call the function. Running it again replaces the secret (both places together).
 *
 *   npm run marking:setup -- staging
 *   npm run marking:setup -- production confirm
 *
 * Never prints the secret. The Gemini API key is separate: npm run gemini:key.
 */
import { randomBytes } from 'node:crypto';
import { writeFileSync, rmSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const PROJECTS = { staging: 'luqrxeagwfwevhskjomn', production: 'onnibnneaxlzlyewhrnf' };
const [target, ...flags] = process.argv.slice(2);
const ref = PROJECTS[target];
if (!ref) {
  console.error('Usage: npm run marking:setup -- staging   |   npm run marking:setup -- production confirm');
  process.exit(2);
}
// "confirm" also works: in PowerShell, npm keeps a --yes for itself instead of passing it on.
if (target === 'production' && !flags.includes('--yes') && !flags.includes('confirm')) {
  console.error('Production: add confirm (npm run marking:setup -- production confirm).');
  process.exit(2);
}

const secret = randomBytes(32).toString('hex');
const url = `https://${ref}.supabase.co/functions/v1/assignment-mark`;
const run = (args) => spawnSync('npx', ['--no-install', 'supabase', ...args],
  { stdio: ['ignore', 'pipe', 'pipe'], shell: process.platform === 'win32', encoding: 'utf8' });

/** The CLI's own error message, shortened, with the secret masked (it is never in the arguments, only in files). */
const why = (r) => `${r.stderr || r.stdout || ''}`.split(secret).join('***').replace(/\s+/g, ' ').trim().slice(0, 300);

const dir = mkdtempSync(join(tmpdir(), 'marking-setup-'));
try {
  const envFile = join(dir, 'secrets.env');
  writeFileSync(envFile, `ASSIGNMENT_MARK_CRON_SECRET=${secret}\n`, { mode: 0o600 });
  let r = run(['secrets', 'set', '--env-file', envFile, '--project-ref', ref, '--yes']);
  if (r.status !== 0) { console.error(`Setting the function secret failed (exit ${r.status}): ${why(r)}. Nothing else changed.`); process.exit(1); }

  const sqlFile = join(dir, 'vault.sql');
  writeFileSync(sqlFile, `
do $$
declare
  v_id uuid;
begin
  select id into v_id from vault.secrets where name = 'assignment_marking_url';
  if v_id is null then perform vault.create_secret('${url}', 'assignment_marking_url', 'AI marking: Edge Function URL');
  else perform vault.update_secret(v_id, '${url}'); end if;
  select id into v_id from vault.secrets where name = 'assignment_marking_secret';
  if v_id is null then perform vault.create_secret('${secret}', 'assignment_marking_secret', 'AI marking: shared secret (same as ASSIGNMENT_MARK_CRON_SECRET)');
  else perform vault.update_secret(v_id, '${secret}'); end if;
end $$;
select count(*) as vault_secrets from vault.secrets where name in ('assignment_marking_url', 'assignment_marking_secret');
`, { mode: 0o600 });
  r = run(['db', 'query', `--remote=${ref}`, '--yes', '-f', sqlFile]);
  if (r.status !== 0 || !/"vault_secrets":\s*2/.test(r.stdout)) {
    console.error(`Storing the Vault secrets failed (exit ${r.status}): ${why(r)}. Run this script again: it replaces both values together.`);
    process.exit(1);
  }
} finally {
  rmSync(dir, { recursive: true, force: true });
}
console.log(`AI marking is wired up on ${target}: the scheduler can now call assignment-mark.`);
console.log('Next: put GEMINI_API_KEY in .env and run  npm run gemini:key -- ' + target + (target === 'production' ? ' confirm' : ''));
