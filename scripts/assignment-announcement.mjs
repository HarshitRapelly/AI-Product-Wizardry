#!/usr/bin/env node
/**
 * Operates the scheduled assignment-deadline emails (migration 20261219006700, Edge Function
 * "assignment-announcement"). Every run creates a new random shared secret and stores it as the function secret
 * ANNOUNCE_SECRET (and, when sending is switched on, in Vault too), so the secret never has to be kept anywhere.
 *
 *   node scripts/assignment-announcement.mjs staging sample m1-deadline-2026-12-19 you@example.com
 *   node scripts/assignment-announcement.mjs staging count
 *   node scripts/assignment-announcement.mjs production switch-on confirm    (scheduled emails go out from now on)
 *   node scripts/assignment-announcement.mjs production switch-off confirm   (no more scheduled emails)
 *   (production needs the word confirm for every command)
 *
 * "sample" sends that day's email only to the given address (subject "[Sample] …"); "count" says how many students
 * the scheduled emails go to. Neither sends anything to students. Never prints the secret or any student address.
 */
import { randomBytes } from 'node:crypto';
import { writeFileSync, rmSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const PROJECTS = { staging: 'luqrxeagwfwevhskjomn', production: 'onnibnneaxlzlyewhrnf' };
const [target, command, ...rest] = process.argv.slice(2);
const args = rest.filter((a) => a !== 'confirm' && a !== '--yes');
const ref = PROJECTS[target];
const usage = 'Usage: node scripts/assignment-announcement.mjs <staging|production> <sample KEY EMAIL | count | switch-on | switch-off> [confirm]';
if (!ref || !['sample', 'count', 'switch-on', 'switch-off'].includes(command)) { console.error(usage); process.exit(2); }
if (target === 'production' && !rest.includes('confirm') && !rest.includes('--yes')) {
  console.error('Production: add confirm at the end.');
  process.exit(2);
}
const [key, sampleTo] = args;
if (command === 'sample' && (!/^[a-z0-9-]+$/.test(key ?? '') || !/^[^<>\s@,]+@[^<>\s@,]+\.[^<>\s@,]+$/.test(sampleTo ?? ''))) {
  console.error(usage);
  process.exit(2);
}

const url = `https://${ref}.supabase.co/functions/v1/assignment-announcement`;
const secret = randomBytes(32).toString('hex');
const run = (a) => spawnSync('npx', ['--no-install', 'supabase', ...a],
  { stdio: ['ignore', 'pipe', 'pipe'], shell: process.platform === 'win32', encoding: 'utf8' });
const why = (r) => `${r.stderr || r.stdout || ''}`.split(secret).join('***').replace(/\s+/g, ' ').trim().slice(0, 300);

const dir = mkdtempSync(join(tmpdir(), 'announce-'));
async function main() {
  if (command === 'switch-off') {
    const sqlFile = join(dir, 'off.sql');
    writeFileSync(sqlFile, `delete from vault.secrets where name in ('announcement_url', 'announcement_secret');
select count(*) as vault_secrets from vault.secrets where name in ('announcement_url', 'announcement_secret');\n`);
    const r = run(['db', 'query', `--remote=${ref}`, '--yes', '-f', sqlFile]);
    if (r.status !== 0 || !/"vault_secrets":\s*0/.test(r.stdout)) { console.error(`Switching off failed: ${why(r)}`); return 1; }
    console.log(`Scheduled announcement emails are switched OFF on ${target}.`);
    return 0;
  }

  // 1. Function secret (and the sample address)
  const envFile = join(dir, 'secrets.env');
  writeFileSync(envFile, `ANNOUNCE_SECRET=${secret}\n${command === 'sample' ? `ANNOUNCE_SAMPLE_TO=${sampleTo}\n` : ''}`, { mode: 0o600 });
  let r = run(['secrets', 'set', '--env-file', envFile, '--project-ref', ref, '--yes']);
  if (r.status !== 0) { console.error(`Setting the function secret failed (exit ${r.status}): ${why(r)}`); return 1; }

  // 2. Vault: switch-on creates/updates it; other commands only keep an existing copy in step.
  const on = command === 'switch-on';
  const sqlFile = join(dir, 'vault.sql');
  writeFileSync(sqlFile, `
do $$
declare
  v_id uuid;
begin
  select id into v_id from vault.secrets where name = 'announcement_secret';
  if v_id is not null then perform vault.update_secret(v_id, '${secret}');
  elsif ${on} then perform vault.create_secret('${secret}', 'announcement_secret', 'Assignment announcements: shared secret (same as ANNOUNCE_SECRET)');
  end if;
  select id into v_id from vault.secrets where name = 'announcement_url';
  if v_id is not null then perform vault.update_secret(v_id, '${url}');
  elsif ${on} then perform vault.create_secret('${url}', 'announcement_url', 'Assignment announcements: Edge Function URL');
  end if;
end $$;
select count(*) as vault_secrets from vault.secrets where name in ('announcement_url', 'announcement_secret');
`, { mode: 0o600 });
  r = run(['db', 'query', `--remote=${ref}`, '--yes', '-f', sqlFile]);
  const m = /"vault_secrets":\s*(\d+)/.exec(r.stdout ?? '');
  if (r.status !== 0 || !m || (on && m[1] !== '2')) { console.error(`Updating Vault failed (exit ${r.status}): ${why(r)}. Run the command again.`); return 1; }
  if (on) {
    console.log(`Scheduled announcement emails are switched ON on ${target}: each due email goes to every registered student.`);
    return 0;
  }

  // 3. Call the function (new secrets can take a few seconds to reach it).
  const body = command === 'sample' ? { mode: 'sample', key } : { mode: 'count' };
  let res, out;
  for (let i = 0; i < 8; i++) {
    res = await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', 'x-announce-secret': secret }, body: JSON.stringify(body) });
    out = await res.json().catch(() => ({}));
    if (res.status !== 401) break;
    await new Promise((ok) => setTimeout(ok, 4000));
  }
  console.log(`HTTP ${res.status} ${JSON.stringify(out)}`);
  return res.ok ? 0 : 1;
}
let code = 1;
try {
  code = await main();
} finally {
  rmSync(dir, { recursive: true, force: true });
}
process.exit(code);
