# Creates the bucket and its public-read policy when the server boots.
# Failures are logged; uploads then fail until storage is reachable.
Rails.application.config.after_initialize do
  next unless defined?(Rails::Server) || defined?(Puma::Server)
  ObjectStore.instance&.ensure_bucket!
rescue StandardError => e
  Rails.logger.error("object storage unavailable (bucket #{Rails.configuration.app.minio_bucket}): #{e.message}")
end
