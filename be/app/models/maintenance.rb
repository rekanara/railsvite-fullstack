# Purges spent tokens, old processed webhooks and old read notifications.
# A Postgres advisory lock keeps it to one instance at a time.
module Maintenance
  LOCK_ID = 742_101

  module_function

  # Returns { ran:, cutoff:, deleted: { name => count } }; ran is false when
  # another instance holds the lock.
  def cleanup
    cutoff = AppSetting.current.maintenance_retention_days.days.ago
    # Transaction-scoped lock: released by COMMIT/ROLLBACK, so it can't leak
    # on a pooled connection if this process dies mid-run.
    ActiveRecord::Base.transaction do
      locked = ActiveRecord::Base.connection.select_value("SELECT pg_try_advisory_xact_lock(#{LOCK_ID})")
      next { ran: false, cutoff: nil, deleted: {} } unless locked

      deleted = {
          userTokens: UserToken.where.not(used_at: nil).or(UserToken.where(expires_at: ...cutoff)).delete_all,
          refreshTokens: RefreshToken.where(expires_at: ...cutoff).or(RefreshToken.where(used_at: ...cutoff)).delete_all,
          webhookEvents: WebhookEvent.where(received_at: ...cutoff, status: "processed").delete_all,
          notifications: Notification.where(created_at: ...cutoff).where.not(read_at: nil).delete_all
      }
      { ran: true, cutoff:, deleted: }
    end
  end
end
