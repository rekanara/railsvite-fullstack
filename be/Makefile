# Same targets as the Go starter. Ruby comes from .ruby-version.
.PHONY: dev run test lint migrate seed gen jobs

dev run: ## API + Solid Queue (in Puma) on APP_PORT (default 3000)
	bin/rails server

test: ## request specs against TEST_DATABASE_URL (docker compose up -d postgres_test)
	RAILS_ENV=test bin/rails db:prepare >/dev/null
	bundle exec rspec

lint: ## autoload paths + syntax
	bin/rails zeitwerk:check

migrate: ## make migrate CMD=rollback for other db tasks
	bin/rails db:$(or $(CMD),migrate)

seed:
	bin/rails db:seed

gen: ## permission catalog -> fe/packages/contracts/src/generated.ts
	bin/rails policy:gen

jobs: ## standalone Solid Queue worker (with SOLID_QUEUE_IN_PUMA=false)
	bin/jobs
