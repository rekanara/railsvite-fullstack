# Jobs here are idempotent (dedupe keys, claims), so transient failures retry.
class ApplicationJob < ActiveJob::Base
  retry_on ActiveRecord::Deadlocked, ActiveRecord::ConnectionNotEstablished, ActiveRecord::LockWaitTimeout,
    wait: :polynomially_longer, attempts: 5
  discard_on ActiveJob::DeserializationError
end
