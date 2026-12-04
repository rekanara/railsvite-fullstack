module Api
  module V1
    module Account
      class NotificationPreferencesController < ApplicationController
        def show = render_ok(pushEnabled: current_user.notification_push_enabled)

        def update
          on = validated(pushEnabled: { required: true, type: :boolean })[:pushEnabled]
          current_user.update!(notification_push_enabled: on)
          AuditLog.record("account.notifications.update", "user", current_user.id, after: { pushEnabled: on })
          render_ok pushEnabled: on
        end
      end
    end
  end
end
