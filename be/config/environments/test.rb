Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = ENV["CI"].present?
  config.consider_all_requests_local = true
  config.cache_store = :memory_store
  config.action_dispatch.show_exceptions = :rescuable
  config.action_mailer.delivery_method = :test
  config.action_mailer.perform_deliveries = true
  config.active_job.queue_adapter = :inline
  # N+1 guard: lazily loading an association on records that came from a
  # collection raises (see ApplicationRecord.strict_loading_mode).
  config.active_record.strict_loading_by_default = true
  config.active_support.deprecation = :stderr
  config.action_controller.raise_on_missing_callback_actions = true
end
