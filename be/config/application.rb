require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"

Bundler.require(*Rails.groups)
Dotenv.load(".env") if defined?(Dotenv) # before config: DATABASE_URL, REDIS_URL...

require_relative "../lib/app_config"

module Railsvite
  class Application < Rails::Application
    config.load_defaults 8.1
    config.autoload_lib(ignore: %w[assets tasks])
    config.api_only = true
    # The refresh token travels in a cookie (web clients), so API mode needs the
    # cookie middleware. It is always Secure; browsers accept that on localhost.
    config.middleware.use ActionDispatch::Cookies
    config.action_dispatch.always_write_cookie = true

    config.app = AppConfig.load
    app = config.app

    config.time_zone = "UTC"
    config.secret_key_base = Digest::SHA256.hexdigest("secret-key-base:#{app.jwt_secret}")
    config.active_record.encryption.primary_key = Digest::SHA256.hexdigest("ar-primary:#{app.refresh_pepper}")
    config.active_record.encryption.deterministic_key = Digest::SHA256.hexdigest("ar-deterministic:#{app.refresh_pepper}")
    config.active_record.encryption.key_derivation_salt = Digest::SHA256.hexdigest("ar-salt:#{app.refresh_pepper}")

    # Redis is optional: without it the cache (permission cache, rate limits)
    # lives in process memory, which is fine for a single instance.
    config.cache_store = app.redis_url ? [ :redis_cache_store, { url: app.redis_url, namespace: "railsvite" } ] : :memory_store

    config.active_job.queue_adapter = :solid_queue

    config.action_mailer.delivery_method = :smtp
    config.action_mailer.smtp_settings = {
      address: app.smtp_host, port: app.smtp_port, user_name: app.smtp_username, password: app.smtp_password,
      authentication: (app.smtp_username ? :plain : nil), open_timeout: 15, read_timeout: 15
    }.compact
    config.action_mailer.perform_deliveries = app.mailer?

    config.log_level = app.log_level == "silent" ? :error : app.log_level.to_sym

    if app.trust_proxy
      # Behind a reverse proxy, X-Forwarded-For carries the client IP.
      config.action_dispatch.trusted_proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES
    end

    if app.cors_origins.any?
      config.middleware.insert_before 0, Rack::Cors do
        allow do
          origins(*app.cors_origins)
          resource "*", headers: %w[Authorization Content-Type X-Client X-Request-Id], methods: :any, credentials: true
        end
      end
    end
  end
end
