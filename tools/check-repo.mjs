/* Repository health check.
 *
 *   node tools/check-repo.mjs
 *
 * This does not need network access or Supabase credentials. It checks that the
 * files the site and tooling promise are actually present, that index.html does
 * not point at a missing local asset, that the service-worker shell exists, and
 * that supabase/ALL.sql matches the numbered migrations.
 */
import { existsSync, readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const problems = [];
const warnings = [];

const required = [
  'index.html',
  'config.js',
  'revuzz-cloud.js',
  'admin-code.js',
  'theme-cinematic.css',
  'theme-cinematic.js',
  'sw.js',
  'manifest.webmanifest',
  'api/sb.js',
  'vercel.json',
  'README.md',
  'CODE_MAP.md',
  'SCHEMA.md',
  'PRIVACY.md',
  'SECURITY.md',
  'supabase/ALL.sql',
  'supabase/verify.sql',
  'supabase/functions/revuzz-ai/index.ts',
  'tools/build-sql.mjs',
  'tools/apply-sql.mjs',
  'tools/backup.mjs',
  'tools/live-test.mjs',
  'vendor/supabase-js-2.120.1.min.js'
];

function rel(file) {
  return relative(root, file) || file;
}
function read(file) {
  return readFileSync(join(root, file), 'utf8');
}
function exists(file) {
  return existsSync(join(root, file));
}

for (const file of required) {
  if (!exists(file)) problems.push(`missing required file: ${file}`);
}

/* Local asset references in index.html must resolve. External URLs, data URLs,
 * anchors and the root path are skipped. */
const html = exists('index.html') ? read('index.html') : '';
for (const match of html.matchAll(/\b(?:src|href)="([^"]+)"/g)) {
  const ref = match[1].trim();
  if (!ref || ref === '/' || /^(?:https?:|data:|blob:|mailto:|#)/i.test(ref)) continue;
  const clean = ref.split(/[?#]/, 1)[0];
  if (!clean) continue;
  const target = clean.startsWith('/') ? clean.slice(1) : clean;
  if (!exists(target)) problems.push(`index.html references missing asset: ${ref}`);
}

/* The service worker's offline shell has to match real files. */
if (exists('sw.js')) {
  const sw = read('sw.js');
  const shell = sw.match(/const SHELL = \[([\s\S]*?)\];/);
  if (!shell) warnings.push('sw.js does not expose a SHELL list');
  else {
    for (const match of shell[1].matchAll(/'([^']+)'/g)) {
      const ref = match[1];
      if (ref === './') continue;
      const target = ref.replace(/^\.\//, '');
      if (!exists(target)) problems.push(`sw.js shell references missing file: ${ref}`);
    }
  }
}

/* ALL.sql must be generated from every numbered migration. */
if (exists('tools/build-sql.mjs')) {
  const builder = read('tools/build-sql.mjs');
  const list = builder.match(/const FILES = \[([\s\S]*?)\];/);
  if (!list) problems.push('tools/build-sql.mjs has no FILES list');
  else {
    const sources = [...list[1].matchAll(/'([^']+)'/g)].map((m) => m[1]);
    const all = exists('supabase/ALL.sql') ? read('supabase/ALL.sql') : '';
    for (const source of sources) {
      if (!exists(`supabase/${source}`)) problems.push(`build-sql lists missing migration: ${source}`);
      if (all && !all.includes(`-- ########## ${source} ##########`)) {
        problems.push(`ALL.sql is missing section: ${source}`);
      }
    }
    const prefixes = new Map();
    for (const source of sources) {
      const prefix = source.split('_')[0];
      prefixes.set(prefix, (prefixes.get(prefix) || 0) + 1);
    }
    for (const [prefix, count] of prefixes) {
      if (count > 1) warnings.push(`migration prefix ${prefix} is reused (expected for legacy 12/17 files)`);
    }
  }
}

if (exists('tools/build-sql.mjs')) {
  const check = spawnSync(process.execPath, [join(root, 'tools', 'build-sql.mjs'), '--check'], {
    cwd: root,
    encoding: 'utf8'
  });
  if (check.status !== 0) {
    problems.push((check.stderr || check.stdout || 'ALL.sql check failed').trim());
  }
}

/* Private data and demo credentials must never be committed. */
const privateFiles = ['DEFENSE.md', 'tools/seed-demo.mjs', 'supabase/demo-reset.sql'];
for (const file of privateFiles) {
  if (exists(file)) {
    const tracked = spawnSync('git', ['ls-files', '--error-unmatch', file], {
      cwd: root,
      encoding: 'utf8'
    });
    if (tracked.status === 0) problems.push(`private file is tracked by git: ${file}`);
  }
}
if (exists('.gitignore') && !read('.gitignore').includes('backups/')) {
  problems.push('.gitignore must keep backups/ private');
}
const backups = spawnSync('git', ['ls-files', 'backups'], { cwd: root, encoding: 'utf8' });
if (backups.status === 0 && backups.stdout.trim()) {
  problems.push('database backups must not be tracked by git');
}

/* The legacy score writer trusts the browser and must stay out of the client. */
if (exists('revuzz-cloud.js')) {
  const cloud = read('revuzz-cloud.js');
  if (/record_game_result/.test(cloud) || /RVMP\.reportGame/.test(html)) {
    problems.push('legacy score reporter is still wired in the browser');
  }
}

/* Backups contain student data; never upload the plaintext export. */
if (exists('.github/workflows/database-backup.yml')) {
  const backup = read('.github/workflows/database-backup.yml');
  if (/path:\s*backups\/\*\.json\.gz/.test(backup)) {
    problems.push('database backup workflow uploads plaintext exports');
  }
  if (!/BACKUP_PASSPHRASE/.test(backup) || !/backups\/\*\.enc/.test(backup)) {
    problems.push('database backup workflow must encrypt exports before upload');
  }
}

/* This is intentionally archived, but it is not loaded by index.html. */
if (exists('tools/bmsh2601-test.js') && !html.includes('bmsh2601-test.js')) {
  warnings.push('tools/bmsh2601-test.js is archived and not loaded by index.html');
}

for (const warning of warnings) console.warn(`WARN  ${warning}`);
for (const problem of problems) console.error(`FAIL  ${problem}`);

if (problems.length) {
  console.error(`\n${problems.length} problem${problems.length === 1 ? '' : 's'} found.`);
  process.exit(1);
}
console.log(`OK    ${required.length} required files, local assets, service-worker shell, SQL build, and private-file rules.`);
