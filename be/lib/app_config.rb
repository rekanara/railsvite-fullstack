require "uri"

# Typed view of the environment, validated once at boot (fail fast on bad
# config). Read it anywhere as `Rails.configuration.app`.
AppConfig = Data.define(
  :env, :port, :web_url, :cors_origins, :trust_proxy,
  :database_url, :redis_url,
  :jwt_secret, :refresh_pepper,
  :super_admin_email, :super_admin_password,
  :smtp_host, :smtp_port, :smtp_username, :smtp_password, :smtp_from,
  :throttle_limit, :login_throttle_limit, :webhook_throttle_limit, :log_level,
  :minio_endpoint, :minio_access_key, :minio_secret_key, :minio_bucket, :minio_use_ssl,
  :minio_public_endpoint, :storage_public_url,
  :firebase_service_account_path,
  :midtrans_server_key, :midtrans_production,
  :sentry_dsn, :sentry_environment, :version
) do
  def self.load(env = ENV)
    errors = []
    str = ->(key, default = nil) { env[key].to_s.strip.presence || default }
    num = lambda do |key, default|
      Integer(str.(key, default.to_s))
    rescue ArgumentError
      errors << "#{key} must be a number"
      default
    end
    required = ->(key) { str.(key) || (errors << "#{key} is required" and nil) }
    bool = ->(key) { str.(key, "false") == "true" }

    config = new(
      env: str.("APP_ENV", "development"),
      port: num.("APP_PORT", 3000),
      web_url: str.("WEB_URL", "http://localhost:5173").delete_suffix("/"),
      cors_origins: str.("CORS_ORIGIN", "").split(",").map(&:strip).reject(&:empty?),
      trust_proxy: bool.("TRUST_PROXY"),
      database_url: required.("DATABASE_URL"),
      redis_url: str.("REDIS_URL"),
      jwt_secret: required.("JWT_ACCESS_SECRET"),
      refresh_pepper: required.("REFRESH_TOKEN_PEPPER"),
      super_admin_email: str.("SUPER_ADMIN_EMAIL", "").downcase,
      super_admin_password: str.("SUPER_ADMIN_PASSWORD", ""),
      smtp_host: str.("SMTP_HOST"),
      smtp_port: num.("SMTP_PORT", 1025),
      smtp_username: str.("SMTP_USERNAME"),
      smtp_password: str.("SMTP_PASSWORD"),
      smtp_from: str.("SMTP_FROM", "noreply@app.local"),
      throttle_limit: num.("THROTTLE_LIMIT", 100),
      login_throttle_limit: num.("LOGIN_THROTTLE_LIMIT", 10),
      webhook_throttle_limit: num.("WEBHOOK_THROTTLE_LIMIT", 300),
      log_level: str.("LOG_LEVEL", "info"),
      minio_endpoint: str.("MINIO_ENDPOINT"),
      minio_access_key: str.("MINIO_ACCESS_KEY"),
      minio_secret_key: str.("MINIO_SECRET_KEY"),
      minio_bucket: str.("MINIO_BUCKET", "app"),
      minio_use_ssl: bool.("MINIO_USE_SSL"),
      minio_public_endpoint: str.("MINIO_PUBLIC_ENDPOINT", "").delete_suffix("/"),
      storage_public_url: str.("STORAGE_PUBLIC_URL", "").delete_suffix("/"),
      firebase_service_account_path: str.("FIREBASE_SERVICE_ACCOUNT_PATH"),
      midtrans_server_key: str.("MIDTRANS_SERVER_KEY"),
      midtrans_production: bool.("MIDTRANS_IS_PRODUCTION"),
      sentry_dsn: str.("SENTRY_DSN"),
      sentry_environment: str.("SENTRY_ENVIRONMENT"),
      version: str.("APP_VERSION")
    )

    errors << "JWT_ACCESS_SECRET must be at least 32 chars" if config.jwt_secret.to_s.size.between?(1, 31)
    errors << "REFRESH_TOKEN_PEPPER must be at least 16 chars" if config.refresh_pepper.to_s.size.between?(1, 15)
    # The repo is public, so the .env.example placeholders are known to
    # everyone: booting production with them would let anyone forge tokens.
    if config.production?
      { "JWT_ACCESS_SECRET" => config.jwt_secret, "REFRESH_TOKEN_PEPPER" => config.refresh_pepper }.each do |key, value|
        errors << "#{key} still has the .env.example placeholder" if value.to_s.downcase.include?("change-me")
      end
    end
    errors << "SMTP_FROM must be an email" unless config.smtp_from.match?(URI::MailTo::EMAIL_REGEXP)
    raise ArgumentError, "invalid config: #{errors.join('; ')}" if errors.any?

    config
  end

  def production? = env == "production"
  def storage? = [ minio_endpoint, minio_access_key, minio_secret_key ].all?(&:present?)
  def payment? = midtrans_server_key.present?
  def push? = firebase_service_account_path.present?
  def mailer? = smtp_host.present?
end
