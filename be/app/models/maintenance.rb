# Purges spent tokens, old processed webhooks and old read notifications.
# A Postgres advisory lock keeps it to one instance at a time.
module Maintenance
  LOCK_ID = 742_101

  module_function

  # Returns { ran:, cutoff:, deleted: { name => count } }; ran is false when
  # another instance holds the lock.
  def cleanup
    cutoff = AppSetting.current.maintenance_retention_days.days.ago
    connection = ActiveRecord::Base.connection
    locked = connection.select_value("SELECT pg_try_advisory_lock(#{LOCK_ID})")
    return { ran: false, cutoff: nil, deleted: {} } unless locked

    begin
      deleted = ActiveRecord::Base.transaction do
        {
          userTokens: UserToken.where.not(used_at: nil).or(UserToken.where(expires_at: ...cutoff)).delete_all,
          refreshTokens: RefreshToken.where(expires_at: ...cutoff).or(RefreshToken.where(used_at: ...cutoff)).delete_all,
          webhookEvents: WebhookEvent.where(received_at: ...cutoff, status: "processed").delete_all,
          notifications: Notification.where(created_at: ...cutoff).where.not(read_at: nil).delete_all
        }
      end
      { ran: true, cutoff:, deleted: }
    ensure
      connection.execute("SELECT pg_advisory_unlock(#{LOCK_ID})")
    end
  end
end
