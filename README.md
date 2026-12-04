# railsvite-fullstack

Reusable fullstack starter: Rails API + Vite/React admin. Each side runs on its own.
The Rails API is a drop-in port of the Go backend in govite-fullstack (same HTTP contract), so the frontend is shared unchanged.

```
be/   Ruby 4.0, Rails 8.1 API-only, Postgres, Solid Queue, RSpec (see be/ARCHITECTURE.md)
fe/   pnpm workspace: apps/admin (Vite SPA), packages/ui (shadcn), packages/contracts (zod)
```

## Features

- Auth: JWT access token + rotating refresh cookie (reuse revokes the session), forgot/reset password (web link or mobile OTP), invites, email verification, session list/revoke, mobile clients via `X-Client: mobile`.
- RBAC: roles, permission catalog, `self|team|all` scopes, role-required TOTP 2FA with backup codes.
- Users: list/sort/filter, bulk actions, soft delete/restore, CSV/XLSX export, CSV import with preview.
- Audit log with filters and CSV export. App settings and public branding. Health, Prometheus-style metrics and system status.
- Notifications: in-app + optional FCM push, device registration and push opt-outs.
- Announcements: drafts, pinning, image upload and one-time notification on publish.
- Optional MinIO/S3-compatible storage: avatars, branding, announcement images, private signed attachments.
- Verified, idempotent Midtrans webhooks; API key management; daily cleanup with a Postgres advisory lock; optional Sentry.

## Setup

```bash
docker compose up -d postgres redis mailpit minio     # postgres :5434, redis :6380, mailpit :8025, MinIO console :9101
cd be && bundle install && cp .env.example .env && make migrate seed
cd fe && pnpm install && cp apps/admin/.env.example apps/admin/.env
```

## Development

```bash
cd be && make dev     # bin/rails server      → http://localhost:3000/api/v1
cd fe && pnpm dev     # admin                 → http://localhost:5173
```

Vite proxies `/api` to `:3000`, so the browser sees one origin (no CORS, refresh cookie just works).
Sign in with `SUPER_ADMIN_EMAIL` / `SUPER_ADMIN_PASSWORD` from `be/.env` (the example values are public: change them before exposing the app).
Super Admin starts without required 2FA; turn it on per role in Roles (the next login shows a QR code). Re-running `make seed` keeps that choice.
Outside production, Swagger UI is at `/api/docs`; raw OpenAPI is at `/api/docs-json` and `/api/docs-yaml`.
Background jobs (announcement fan-out, mail, the daily cleanup) run on Solid Queue inside Puma; set `SOLID_QUEUE_IN_PUMA=false` and run `make jobs` to split them out.

## Verification

```bash
docker compose up -d postgres_test && cd be && make check   # rubocop, brakeman, bundler-audit, request specs (storage specs run when MinIO is configured)
cd fe && pnpm lint && pnpm typecheck && pnpm test && pnpm build
scripts/e2e.sh                                                # browser e2e (Playwright), needs postgres_test
API_BASE_URL=http://localhost:3000/api/v1 scripts/smoke.sh   # SUPER_ADMIN_* must not require 2FA
```

Contract parity with the Go backend (on demand): run a govite API and this API against throwaway databases seeded with the same super admin, then

```bash
scripts/parity.py http://localhost:3001/api/v1 http://localhost:3000/api/v1   # exit 1 on any status/error/shape drift
```

## Adding a frontend (e.g. SEO landing)

```bash
cd fe && pnpm create astro@latest apps/landing
```

Add `"@app/ui": "workspace:*"` (and `@astrojs/react` for React islands), import `@app/ui/globals.css`.
`packages/ui` already scans `apps/*/src/**/*.astro` for Tailwind classes.

## Production checklist

- `APP_ENV=production`, strong `JWT_ACCESS_SECRET`, `REFRESH_TOKEN_PEPPER`, `SUPER_ADMIN_PASSWORD`.
- Serve web and API on one origin behind HTTPS (refresh cookie is `Secure`, path `/api/v1/auth`). If they must be on separate origins, set `CORS_ORIGIN` and `VITE_API_BASE_URL`.
- Behind a reverse proxy set `TRUST_PROXY=true` so rate limits see the client IP.
- Set `REDIS_URL` when running more than one API instance (shared rate limits, permission cache).
- Run `migrate` before serving traffic (`docker compose -f docker-compose.prod.yml run --rm migrate`, or `bin/rails db:migrate`); `seed` after changing the permission catalog.
- Replace every placeholder from `.env.example` (`JWT_ACCESS_SECRET`, `REFRESH_TOKEN_PEPPER`, `SUPER_ADMIN_PASSWORD`, MinIO keys). With `APP_ENV=production` the API refuses to boot while the JWT secret or pepper still contains `change-me`.
- Turn on required 2FA for the Super Admin role after the first sign-in.
- Optional production stack: `docker-compose.prod.yml` serves the SPA and proxies `/api` to the API.

## License

MIT, see [LICENSE](LICENSE).
