#!/usr/bin/env node
/**
 * Puts the Gemini API key from the project's .env file into the Edge Function secrets, so AI marking of assignments
 * starts (the scheduler picks up waiting submissions within a minute).
 *
 *   npm run gemini:key -- staging
 *   npm run gemini:key -- production confirm
 *
 * Reads GEMINI_API_KEY (and optional GEMINI_MODEL) from .env, else .env.local. NEVER prints the key. Only these two
 * values are sent to Supabase (not the rest of the file). Before saving, it asks Google whether the key works and the
 * model exists (the key goes only to Google, in a header).
 *
 * The key must NOT be named VITE_…: Vite would put it into the public website. Plain GEMINI_API_KEY never reaches
 * the browser.
 */
import { existsSync, readFileSync, writeFileSync, rmSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const PROJECTS = { staging: 'luqrxeagwfwevhskjomn', production: 'onnibnneaxlzlyewhrnf' };
const DEFAULT_MODEL = 'gemini-3.8-flash'; // keep in step with supabase/functions/assignment-mark/marking.ts

const [target, ...flags] = process.argv.slice(2);
const ref = PROJECTS[target];
if (!ref) {
  console.error('Usage: npm run gemini:key -- staging   |   npm run gemini:key -- production confirm');
  process.exit(2);
}
// "confirm" also works: in PowerShell, npm keeps a --yes for itself instead of passing it on.
if (target === 'production' && !flags.includes('--yes') && !flags.includes('confirm')) {
  console.error('Production: add confirm (npm run gemini:key -- production confirm).');
  process.exit(2);
}

function readEnv(file) {
  if (!existsSync(file)) return null;
  const out = {};
  for (const line of readFileSync(file, 'utf8').split(/\r?\n/)) {
    const m = /^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$/.exec(line);
    if (m) out[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2').trim();
  }
  return out;
}

const files = ['.env', '.env.local'].map((f) => ({ f, v: readEnv(f) })).filter((x) => x.v);
for (const { f, v } of files) {
  if (Object.keys(v).some((k) => /^VITE_.*GEMINI/i.test(k))) {
    console.error(`${f} has a VITE_…GEMINI variable: Vite would publish it in the website. Rename it to GEMINI_API_KEY and run again.`);
    process.exit(1);
  }
}
const source = files.find((x) => x.v.GEMINI_API_KEY);
if (!source) {
  console.error('No GEMINI_API_KEY found in .env or .env.local. Add a line:  GEMINI_API_KEY=your-key');
  process.exit(1);
}
const key = source.v.GEMINI_API_KEY;
const model = (source.v.GEMINI_MODEL || '').trim();
if (/\s/.test(key) || key.length < 20) {
  console.error(`GEMINI_API_KEY in ${source.f} does not look like an API key (too short or has spaces).`);
  process.exit(1);
}
if (model && !/^[a-z0-9][a-z0-9.\-]{1,80}$/.test(model)) {
  console.error(`GEMINI_MODEL in ${source.f} is not a valid model name.`);
  process.exit(1);
}

// Does Google accept the key, and is the model available to it?
const useModel = model || DEFAULT_MODEL;
try {
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(useModel)}`, {
    headers: { 'x-goog-api-key': key },
  });
  if (res.status === 400 || res.status === 401 || res.status === 403) {
    console.error(`Google rejected the key (HTTP ${res.status}). Check GEMINI_API_KEY in ${source.f}. Nothing was saved.`);
    process.exit(1);
  }
  if (res.status === 404) {
    console.error(`The key works, but the model "${useModel}" is not available to it. Set GEMINI_MODEL in ${source.f} to a model listed in Google AI Studio. Nothing was saved.`);
    process.exit(1);
  }
  if (!res.ok) console.warn(`Google answered HTTP ${res.status} while checking the key; saving it anyway.`);
  else console.log(`Key accepted by Google; model ${useModel} is available.`);
} catch {
  console.warn('Could not reach Google to check the key; saving it anyway.');
}

// Hand only these values to the Supabase CLI, through a private temporary file that is deleted right away.
const dir = mkdtempSync(join(tmpdir(), 'gemini-key-'));
const tmp = join(dir, 'secrets.env');
try {
  writeFileSync(tmp, `GEMINI_API_KEY=${key}\n${model ? `GEMINI_MODEL=${model}\n` : ''}`, { mode: 0o600 });
  const r = spawnSync('npx', ['--no-install', 'supabase', 'secrets', 'set', '--env-file', tmp, '--project-ref', ref, '--yes'],
    { stdio: ['ignore', 'pipe', 'pipe'], shell: process.platform === 'win32', encoding: 'utf8' });
  if (r.status !== 0) {
    const why = `${r.stderr || r.stdout || ''}`.split(key).join('***').replace(/\s+/g, ' ').trim().slice(0, 300);
    console.error(`Saving the secret on ${target} failed (supabase secrets set exited with ${r.status}): ${why}. Nothing else was changed.`);
    process.exit(1);
  }
} finally {
  rmSync(dir, { recursive: true, force: true });
}
console.log(`Saved GEMINI_API_KEY${model ? ' and GEMINI_MODEL' : ''} for ${target}. AI marking starts within about a minute;`);
console.log('see Admin → Assignments ("AI marking is on"). Marks stay hidden from students until an admin releases them.');
