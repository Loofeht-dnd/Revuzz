/* Apply one SQL migration through the Supabase Management API.
 *
 *   SUPABASE_ACCESS_TOKEN=sbp_... node tools/apply-sql.mjs supabase/18_admin_console.sql
 *
 * Intended for repository maintainers. The token must belong to an account
 * with access to the project.
 */

import { readFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const token = process.env.SUPABASE_ACCESS_TOKEN;
if (!token) {
  console.error('SUPABASE_ACCESS_TOKEN is not set.');
  process.exit(2);
}

const arg = process.argv[2];
if (!arg) {
  console.error('Usage: node tools/apply-sql.mjs supabase/<migration>.sql');
  process.exit(2);
}
const file = join(root, arg);
const rel = relative(root, file);
if (!/^supabase\/[A-Za-z0-9_.-]+\.sql$/.test(rel)) {
  console.error('Refusing to run a file outside supabase/*.sql');
  process.exit(2);
}

const proxy = readFileSync(join(root, 'api', 'sb.js'), 'utf8');
const match = proxy.match(/https:\/\/([a-z0-9]+)\.supabase\.co/);
const ref = process.env.SUPABASE_PROJECT_REF || (match && match[1]);
if (!ref) {
  console.error('Could not find the Supabase project ref.');
  process.exit(2);
}

const sql = readFileSync(file, 'utf8');
const res = await fetch(`https://api.supabase.com/v1/projects/${ref}/database/query`, {
  method: 'POST',
  headers: {
    Authorization: `Bearer ${token}`,
    'Content-Type': 'application/json'
  },
  body: JSON.stringify({ query: sql })
});

const text = await res.text();
if (!res.ok) {
  console.error(`Migration failed (${res.status}): ${text.slice(0, 2000)}`);
  process.exit(1);
}
console.log(`Applied ${rel} (${sql.length} bytes)`);
