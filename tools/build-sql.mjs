/* Build supabase/ALL.sql from the numbered migration files.
 *
 * The deploy story is: run ONE file in the Supabase SQL Editor. To keep that
 * file honest, it is generated here from the numbered sources rather than
 * edited by hand.
 *
 *   node tools/build-sql.mjs          # write ALL.sql
 *   node tools/build-sql.mjs --check  # fail if ALL.sql is out of date
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const dir = join(here, '..', 'supabase');
const FILES = ['01_schema.sql', '02_functions.sql', '03_policies.sql', '04_seed.sql', '05_hardening.sql', '06_rooms_chat.sql', '07_admin.sql', '08_economy.sql', '09_password_reset.sql', '10_self_reset.sql', '11_lesson_questions.sql', '12_room_sync.sql', '12_rooms_sync.sql', '13_shop_catalog.sql', '14_shop_ownership_repair.sql', '15_privacy.sql', '16_room_privacy.sql', '17_bmsh_restriction.sql', '17_recovery_codes.sql', '18_admin_console.sql', '19_social_reports.sql', '20_presence.sql', '21_bug_report_media.sql', '23_card_clash_colors.sql', '24_top_strand.sql', '25_upload_limit.sql', '26_boss_reveal.sql', '27_peer_review.sql', '28_security_cleanup.sql'];
const OUT = join(dir, 'ALL.sql');

const parts = FILES.map((name) => {
  const body = readFileSync(join(dir, name), 'utf8').replace(/\r\n/g, '\n').replace(/\s+$/, '');
  return `-- ########## ${name} ##########\n${body}\n`;
});

const next = parts.join('\n') + '\n';
const prev = existsSync(OUT) ? readFileSync(OUT, 'utf8').replace(/\r\n/g, '\n') : '';

if (process.argv.includes('--check')) {
  if (prev !== next) {
    console.error('ALL.sql is out of date - run: node tools/build-sql.mjs');
    process.exit(1);
  }
  console.log('ALL.sql is up to date (' + next.length + ' bytes)');
  process.exit(0);
}

writeFileSync(OUT, next);
console.log(`ALL.sql ${prev.length} -> ${next.length} bytes (${FILES.length} files)`);
