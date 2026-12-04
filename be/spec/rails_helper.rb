# Request specs run the whole stack against TEST_DATABASE_URL, each example in
# a rolled-back transaction. Env set here wins over .env (dotenv never
# overrides).
ENV["RAILS_ENV"] ||= "test"
ENV["MIDTRANS_SERVER_KEY"] = "test-server-key"
ENV["WEB_URL"] = "http://web.test"
ENV["THROTTLE_LIMIT"] = ENV["LOGIN_THROTTLE_LIMIT"] = "100000"
ENV["SENTRY_DSN"] = ""
require "spec_helper"
require_relative "../config/environment"
abort("The Rails environment is running in production mode!") if Rails.env.production?
require "rspec/rails"
Rails.root.glob("spec/support/**/*.rb").sort.each { require it }

ActiveRecord::Migration.maintain_test_schema!

RSpec.configure do |config|
  # Start from empty tables (db:prepare may have seeded the test database).
  config.before(:suite) do
    conn = ActiveRecord::Base.connection
    conn.truncate_tables(*(conn.tables - %w[schema_migrations ar_internal_metadata]))
  end
  config.use_transactional_fixtures = true
  config.filter_rails_from_backtrace!
  config.include ApiHelpers, type: :request
  config.before { Rails.cache.clear; ActionMailer::Base.deliveries.clear }
end
