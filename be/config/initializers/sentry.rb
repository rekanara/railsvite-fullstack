# Error tracking, only when SENTRY_DSN is set.
if (dsn = Rails.configuration.app.sentry_dsn)
  Sentry.init do |config|
    config.dsn = dsn
    config.environment = Rails.configuration.app.sentry_environment || Rails.configuration.app.env
    config.traces_sample_rate = 1.0
  end
end
