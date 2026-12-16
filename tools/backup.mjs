/* ============================================================
   Revuzz logical database backup
   Exports the public tables and Supabase auth tables as one
   gzipped JSON file. The SQL migrations remain the schema source.

   Usage:
     SUPABASE_ACCESS_TOKEN=sbp_... node tools/backup.mjs

   The token needs access to the Supabase project. The output goes to
   backups/ and is ignored by git because it contains student data and
   password hashes.
   ============================================================ */

import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { gzipSync } from 'node:zlib';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const token = process.env.SUPABASE_ACCESS_TOKEN;
if (!token) {
  console.error('SUPABASE_ACCESS_TOKEN is not set.');
  process.exit(2);
}

const proxy = readFileSync(join(root, 'api', 'sb.js'), 'utf8');
const match = proxy.match(/https:\/\/([a-z0-9]+)\.supabase\.co/);
const ref = process.env.SUPABASE_PROJECT_REF || (match && match[1]);
if (!ref) {
  console.error('Could not find the Supabase project ref.');
  process.exit(2);
}

const endpoint = `https://api.supabase.com/v1/projects/${ref}/database/query`;

async function query(sql) {
  const res = await fetch(endpoint, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json'
    },
    body: JSON.stringify({ query: sql })
  });
  const text = await res.text();
  let data;
  try { data = JSON.parse(text); } catch { data = text; }
  if (!res.ok) {
    throw new Error(`Supabase query failed (${res.status}): ${String(text).slice(0, 500)}`);
  }
  return data;
}

const tables = await query(
  "select table_name from information_schema.tables " +
  "where table_schema = 'public' and table_type = 'BASE TABLE' order by table_name;"
);
const names = (Array.isArray(tables) ? tables : []).map((row) => row.table_name);
if (!names.length) {
  console.error('No public base tables found.');
  process.exit(1);
}

const dump = {
  project_ref: ref,
  created_at: new Date().toISOString(),
  format: 'revuzz-logical-json-v1',
  public_tables: {},
  auth_tables: {}
};

for (const name of names) {
  const safe = name.replace(/"/g, '""');
  const rows = await query(
    `select coalesce(json_agg(t), '[]'::json) as rows from public."${safe}" t;`
  );
  dump.public_tables[name] = Array.isArray(rows) && rows[0] ? rows[0].rows : [];
  console.log(`public.${name}: ${dump.public_tables[name].length} rows`);
}

for (const name of ['users', 'identities']) {
  const rows = await query(
    `select coalesce(json_agg(t), '[]'::json) as rows from auth."${name}" t;`
  );
  dump.auth_tables[name] = Array.isArray(rows) && rows[0] ? rows[0].rows : [];
  console.log(`auth.${name}: ${dump.auth_tables[name].length} rows`);
}

const dir = join(root, 'backups');
mkdirSync(dir, { recursive: true, mode: 0o700 });
const stamp = new Date().toISOString().replace(/[:.]/g, '-');
const file = join(dir, `revuzz-${stamp}.json.gz`);
const bytes = gzipSync(Buffer.from(JSON.stringify(dump), 'utf8'), { level: 9 });
writeFileSync(file, bytes, { mode: 0o600 });
console.log(`backup written: ${file} (${bytes.length} bytes)`);
