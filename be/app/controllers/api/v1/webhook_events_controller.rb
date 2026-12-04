module Api
  module V1
    class WebhookEventsController < ApplicationController
      requires_permission "webhooks.manage"

      def index
        page, limit, = pagination
        events = WebhookEvent.all
        provider = query_string(:provider, max: 50)&.strip.presence
        status = query_in(:status, WebhookEvent::STATUSES)
        events = events.where(provider:) if provider
        events = events.where(status:) if status
        rows = events.order(received_at: :desc, id: :desc).limit(limit).offset((page - 1) * limit)
        render_page rows.map(&:as_json), total: events.count, page:, limit:
      end

      # Reprocesses a failed event.
      def replay
        event = WebhookEvent.find_by(id: uuid_param) or raise WebhookEvent::NotFound
        duplicate = event.replay!
        AuditLog.record("webhook.replay", "webhook_event", event.id, after: { duplicate: })
        render_ok duplicate:
      end
    end
  end
end
