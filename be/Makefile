# Same targets as the Go starter. Ruby comes from .ruby-version.
.PHONY: dev run test lint security check migrate seed gen jobs

dev run: ## API + Solid Queue (in Puma) on APP_PORT (default 3000)
	bin/rails server

test: ## request specs against TEST_DATABASE_URL (docker compose up -d postgres_test)
	RAILS_ENV=test bin/rails db:prepare >/dev/null
	bundle exec rspec

lint: ## style (rubocop-rails-omakase) + autoloading
	bin/rubocop
	bin/rails zeitwerk:check

security: ## static analysis + known-vulnerable gems
	bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error
	bin/bundler-audit

check: lint security test ## everything CI runs for the backend

migrate: ## make migrate CMD=rollback for other db tasks
	bin/rails db:$(or $(CMD),migrate)

seed:
	bin/rails db:seed

gen: ## permission catalog -> fe/packages/contracts/src/generated.ts
	bin/rails policy:gen

jobs: ## standalone Solid Queue worker (with SOLID_QUEUE_IN_PUMA=false)
	bin/jobs
