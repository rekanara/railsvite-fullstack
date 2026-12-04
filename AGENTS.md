# railsvite-fullstack

Rails port of the Go starter (govite-fullstack). HTTP contract (paths, envelope, cookies, error codes) is kept identical so the admin app works unchanged.

## Layout

- `be/`: Rails 8.1 API-only app on Ruby 4.0 (`.ruby-version`). Controllers in `app/controllers/api/v1` (self-service under `account/`), cross-cutting concerns in `app/controllers/concerns`, domain rules in `app/models`, multi-model flows in `app/services`, jobs in `app/jobs`. Map from the Go packages in `be/ARCHITECTURE.md`.
- `fe/`: pnpm workspace, no Turbo. `apps/admin` (package `admin`), `packages/ui` (`@app/ui`), `packages/contracts` (`@app/contracts`, consumed from `src`, no build).
- `docker-compose.yml` at root: infra only (postgres 5434, postgres_test 5436, redis 6380, mailpit 1025/8025, MinIO 9100/9101).

## Commands

- BE (in `be/`): `make check` = `lint` (rubocop-rails-omakase, zeitwerk) + `security` (brakeman, bundler-audit; justify any ignore inline) + `test` (needs `postgres_test`); `bin/ci` runs the same, `make migrate`, `make seed`, `make gen`, `make dev`. Homebrew Ruby: `export PATH="/opt/homebrew/opt/ruby/bin:/opt/homebrew/lib/ruby/gems/4.0.0/bin:$PATH"`.
- FE (in `fe/`): `pnpm lint && pnpm typecheck && pnpm test && pnpm build`; single app `pnpm --filter admin <script>`.
- Browser e2e: `scripts/e2e.sh` (Playwright in `fe/apps/e2e`; prepares and seeds the DB at `DATABASE_URL`, default `postgres_test`, runs Rails on :3010 and the admin preview). First run: `pnpm --filter e2e exec playwright install chromium`.
- Smoke: `scripts/smoke.sh` (`API_BASE_URL`, `SUPER_ADMIN_*`; the user must not need 2FA).

## Backend rules

- Every response goes through `Envelope` (`{data,meta?,error?,status}`, Indonesian `messageInd` in `Envelope::MESSAGE_IND`). Controllers use `render_ok` / `render_created` / `render_page` / `head :no_content` / `send_download`.
- Errors: `ApiError.define(status, CODE, message)` constants next to the code that raises them; `ErrorHandling` renders them. Don't render error JSON by hand.
- Input: `validated(field: { required:, type:, length:, in:, uuid:, email: ... })`, `pagination`, `query_*` helpers. They read `input` (query + body); never read `params[:action]`/`params[:controller]` (Rails routing keys, but also real API fields).
- Routes: public actions declare `allow_unauthenticated_access`; self-service lives under `Api::V1::Account` (login only); everything else declares `requires_permission "resource.action"` (unknown keys raise at load). Keep `config/openapi/openapi.json` in sync; `spec/requests/openapi_spec.rb` fails on drift. Docs are off in production.
- Permission catalog and security limits live only in `app/models/policy.rb`. After editing: `make gen` (writes `fe/packages/contracts/src/generated.ts`) and `make seed`.
- Schema changes = a new migration in `db/migrate`. Tables plural snake_case, ids UUIDv7 (assigned in `ApplicationRecord`).
- Multi-step writes in a transaction. Mutations call `AuditLog.record(action, entity_type, id, before:, after:)` (secrets redacted). The caller is `Current.user_id` / `current_user`.
- Role grants cache in `Rails.cache` (`role-permissions:<roleId>`, 60s, Redis when `REDIS_URL`); call `Role.invalidate_grants` on change. Rate limits use the same store.
- Passwords: argon2id PHC (Go/Nest hashes verify). 2FA secret via Active Record Encryption keyed from `REFRESH_TOKEN_PEPPER`.
- Jobs: Active Job on Solid Queue (same DB, runs in Puma; `config/recurring.yml` for the daily cleanup).
- Tests: RSpec request specs in `spec/requests` against real Postgres (`TEST_DATABASE_URL`), each example in a rolled-back transaction; helpers in `spec/support/api_helpers.rb`. Test env sets `strict_loading_by_default` (N+1 raises: preload with `includes`), WebMock blocks outbound HTTP, and a full run fails if any `/api/v1` action has no request spec (`spec/support/route_coverage.rb`).
- Permission scopes: `scoped(relation, :column)` limits a query to the caller's own rows unless the grant's scope is `all` (used by audit).

## Frontend rules

- Admin app: TanStack Router file routes in `src/routes` (thin wiring), pages and API clients in `src/features/<name>`. API base defaults to `/api/v1` (Vite proxy in dev).
- shadcn: `pnpm dlx shadcn@latest add <name> -c apps/admin` from `fe/`; primitives land in `packages/ui`.
- `apps/admin/src/routeTree.gen.ts` is generated; run `pnpm --filter admin exec vite build` after route changes before typecheck.
- New app (e.g. Astro landing): `apps/<name>`, depend on `@app/ui` / `@app/contracts`.
