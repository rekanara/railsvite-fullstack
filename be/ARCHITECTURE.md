# Backend architecture (Rails)

A Rails 8 API-only app that replaces the Go backend (`govite-fullstack/be`) one for one: same paths, envelope, cookies, status codes and error codes, so `fe/` runs unchanged. It follows plain Rails conventions (fat models, thin controllers, concerns) rather than copying the Go layering.

## Request flow

```
Rack (CORS, cookies, request id)
  └─ config/routes.rb            namespace :api / :v1, catch-all → 401/404 envelope
      └─ ApplicationController   includes the concerns below
          ├─ ErrorHandling       rescue_from → envelope with code + messageInd
          ├─ ParamValidation     validated(field: rules), pagination, query_* helpers
          ├─ Throttling          throttle :login, to: N (Rails.cache, Redis when set)
          ├─ Authentication      Bearer JWT → Current.user_id / role_id / session_id
          └─ Authorization       requires_permission "users.manage" → Current.scope
              └─ Api::V1::*Controller  →  models / services  →  render_ok / render_page
```

Every JSON answer goes through `Envelope` (`app/models/envelope.rb`): `{data, meta?, error?, status{code,name,type,message,messageInd,timeStamp}}`, with timestamps in WIB (+07:00, milliseconds).

## Layout

| Path | What lives there |
|---|---|
| `app/controllers/api/v1/` | One controller per resource; `account/` holds self-service (`/account/*`, login only). |
| `app/controllers/concerns/` | Cross-cutting request behaviour (errors, validation, throttling, authn, authz). |
| `app/errors/api_error.rb` | `ApiError.define(status, CODE, message)`; each feature declares its errors as constants next to the code that raises them (`User::NotFound`, `AuthController::MissingRefresh`). |
| `app/models/` | Active Record models with the domain rules (`User#soft_delete!`, `Role#replace_permissions!`, `Session.rotate!`), plus plain modules for non-table concepts (`Policy`, `Envelope`, `ObjectStore`, `Spreadsheet`, `SystemHealth`, `Maintenance`). |
| `app/services/` | Multi-model flows that are not one model's job: `SignIn`, `PasswordReset`, `Notifier`, `PushClient`. |
| `app/jobs/` | Solid Queue jobs: `AnnouncementBroadcastJob`, `CleanupJob` (recurring, see `config/recurring.yml`). |
| `app/mailers/`, `app/views/layouts/branded.html.erb` | Branded multipart mails (brand read from settings at send time). |
| `lib/app_config.rb` | Typed env config (`Rails.configuration.app`), validated at boot. |
| `lib/tasks/policy.rake` | `bin/rails policy:gen` writes `fe/packages/contracts/src/generated.ts`. |
| `config/openapi/openapi.json` | The OpenAPI document served at `/api/docs*` outside production. |
| `db/migrate/`, `db/seeds.rb` | Schema (plural table names, UUIDv7 ids) and the idempotent seed. |
| `spec/requests/` | Request specs against a real Postgres (`TEST_DATABASE_URL`). |

## Go → Rails map

| Go | Rails |
|---|---|
| `cmd/api` (serve) | `bin/rails server` (Puma; Solid Queue runs inside it via `plugin :solid_queue`) |
| `cmd/api migrate` / `seed` | `bin/rails db:migrate` / `db:seed` (`make migrate seed`; the Docker image keeps `migrate`/`seed` args) |
| `cmd/gen` | `bin/rails policy:gen` (`make gen`) |
| `internal/server/wire.go` | Rails boot: `config/application.rb`, initializers, autoloading. No manual wiring. |
| `internal/platform/config` | `lib/app_config.rb` (`Rails.configuration.app`) |
| `internal/platform/httpx` (envelope, ErrorHandler, Body/Query) | `Envelope`, `ErrorHandling`, `ParamValidation` |
| `internal/kernel` errors (`kernel.E`) | `ApiError.define` |
| `kernel.PrincipalFrom(ctx)` | `Current.user_id`, `role_id`, `session_id`, `scope` (`ActiveSupport::CurrentAttributes`); `current_user` in controllers |
| `kernel.Tx.Do` | `ActiveRecord::Base.transaction` / `Model.transaction` |
| `kernel.Auditor.Record` | `AuditLog.record(action, entity_type, id, before:, after:)` (secrets redacted) |
| `kernel.NewID` (UUIDv7) | `ApplicationRecord` `before_create` with `SecureRandom.uuid_v7` |
| `rbac.Guarded` + `"resource.action"` | `requires_permission "resource.action"` (unknown keys raise at class load) |
| `rbac.Invalidate`, Redis cache `role-permissions:<id>` | `Role.grants_for` / `Role.invalidate_grants` on `Rails.cache` (60 s, same key) |
| `internal/policy` | `app/models/policy.rb` |
| `platform/postgres` (pgx, sqlc, goose) | Active Record + migrations; `db/schema.rb` |
| `platform/crypto` (argon2id, AES-GCM) | `argon2` gem (same PHC format, existing hashes verify), Active Record Encryption for the TOTP secret (keys derived from `REFRESH_TOKEN_PEPPER`) |
| `platform/mail` | Action Mailer (SMTP; `:test` in specs) |
| `platform/storage` (MinIO) | `ObjectStore` on `aws-sdk-s3` (path-style, presigned GETs) |
| `platform/fcm` | `PushClient` (FCM HTTP v1, service-account JWT) |
| `platform/xport` | `Spreadsheet` (`csv`, `caxlsx` with formula escaping) |
| `platform/docs` | `DocsController` + `config/openapi/openapi.json` |
| in-memory / Redis rate limiter | `throttle` (built-in `rate_limit`, `Rails.cache` store) |
| goroutine jobs, cron | Active Job on Solid Queue, `config/recurring.yml` |
| daily cleanup advisory lock | `Maintenance.cleanup` with `pg_try_advisory_xact_lock` (skips when another worker holds it) |
| `internal/server/server_test.go` | `spec/requests/*_spec.rb` (`openapi_spec.rb` is the route-drift check) |

Feature packages map by name: `auth` → `AuthController`, `PasswordsController`, `InvitationsController`, `EmailVerificationsController`, `Account::*`, `SignIn`, `PasswordReset`; `users`/`roles`/`rbac` → `UsersController`, `RolesController`, `PermissionsController`, `User`, `Role`; `audit` → `AuditLogsController`; `settings` → `SettingsController`, `AppSetting`; `system` → `SystemController`, `HealthController`; `announcements` → `AnnouncementsController`; `notify` → `NotificationsController`, `DevicesController`, `Notifier`; `files` → `AttachmentsController`, `Account::AvatarsController`; `integrations` → `WebhooksController`, `WebhookEventsController`, `ApiKeysController`.

## Conventions

- Add a route: declare it in `config/routes.rb`, add the action with `requires_permission` (or `allow_unauthenticated_access`), document it in `config/openapi/openapi.json`. `spec/requests/openapi_spec.rb` fails on drift.
- Add a permission: edit `Policy::PERMISSIONS`, then `make gen seed`.
- Add an error: `Thing = ApiError.define(:conflict, "THING_TAKEN", "...")`, plus its Indonesian text in `Envelope::MESSAGE_IND`.
- Read input through `validated(...)` / `input`, not `params`: `params[:action]` and `params[:controller]` are Rails routing keys, and both `action` names are real API fields (bulk users, audit filter).
- Mutations call `AuditLog.record`. Multi-row writes go in a transaction.
- New tables: a migration, a model, and nothing else. Specs run inside a rolled-back transaction.
- `scope` on a grant (`self`/`team`/`all`) is enforced with `scoped(relation, :column)`; today only audit rows are per-user (Go ignores scopes, a deliberate deviation).
- Tests: N+1 raises in specs (`strict_loading_by_default`), outbound HTTP is blocked (WebMock), and every `/api/v1` action needs a request spec (`spec/support/route_coverage.rb`).
- Ruby is pinned to 4.0.10 (`.ruby-version`, Dockerfile) for CVE-2026-132825.
