# Security policy

## Reporting a problem

Do not open a public issue with exploit details, student data, or a secret.
Use GitHub's private **Security → Report a vulnerability** flow for this
repository. If that is unavailable, contact the repository owner directly and
include only the minimum information needed to reproduce the problem.

## Secrets and student data

- Never commit a Supabase secret key (`sb_secret_…`), a `service_role` JWT, an
  AI provider key, or a database export. The browser must only ever receive the
  publishable key through the same-origin `/api/sb` proxy.
- `DEFENSE.md`, `tools/seed-demo.mjs`, `supabase/demo-reset.sql`, and `backups/`
  are intentionally local-only and ignored by git.
- The database backup workflow must upload only encrypted `.enc` files. It uses
  the `BACKUP_PASSPHRASE` Actions secret; losing that passphrase makes the
  backup unrecoverable.
- This repository is public. Treat every committed file, workflow log, issue,
  pull request, and artifact as public.

## Supported version

Security fixes are applied to `main`. Older branches and cached browser bundles
are not supported.

## Security boundaries

- Supabase Auth owns passwords. The app never stores or logs them.
- Row-level security and `SECURITY DEFINER` RPCs enforce access. The browser
  proxy is a convenience and rate-limit floor, not an authorization layer.
- `revuzz_record_game` is the only match writer. The legacy
  `record_game_result` function is revoked by `28_security_cleanup.sql`.
- AI keys stay in Supabase Edge Function secrets. The browser sends the student
  JWT, and the function checks the session and quota before calling a provider.
