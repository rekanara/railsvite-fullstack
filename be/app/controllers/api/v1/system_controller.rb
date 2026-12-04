module Api
  module V1
    # Admin status page and on-demand maintenance.
    class SystemController < ApplicationController
      requires_permission "settings.manage"

      def status
        database, redis, = SystemHealth.checks
        app = Rails.configuration.app
        render_ok(
          version: app.version, environment: app.env, uptimeSeconds: SystemHealth.uptime_seconds,
          checks: { database:, redis: },
          integrations: { storage: ObjectStore.enabled?, push: PushClient.instance.present?, payment: app.payment?, mailer: app.mailer? }
        )
      end

      def cleanup = render_created(Maintenance.cleanup)
    end
  end
end
