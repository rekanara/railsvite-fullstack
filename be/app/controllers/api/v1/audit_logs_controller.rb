module Api
  module V1
    class AuditLogsController < ApplicationController
      requires_permission "audit.view"

      def index
        page, limit, = pagination
        logs = scoped(AuditLog.filtered(filters), :actor_id)
        render_page logs.limit(limit).offset((page - 1) * limit).map(&:as_json), total: logs.count, page:, limit:
      end

      def export
        rows = scoped(AuditLog.filtered(filters), :actor_id).limit(AuditLog::EXPORT_LIMIT).map do |log|
          [ log.created_at, log.action, log.entity_type, log.entity_id, log.actor_id.to_s, log.before.to_json, log.after.to_json ]
        end
        table = [ %w[createdAt action entityType entityId actorUserId before after], *rows ]
        send_download Spreadsheet.csv(table), filename: "audit-#{Time.current.utc.to_date.iso8601}.csv", type: "text/csv; charset=utf-8"
      end

      private

      def filters
        {
          actor_id: query_uuid(:actorUserId), user_id: query_uuid(:userId),
          entity_type: query_string(:entityType, max: 50), entity_id: query_string(:entityId, max: 100),
          action: query_string(:action, max: 100),
          from: date_query(:from), to: date_query(:to)&.+(1.day) # `to` includes the whole day
        }
      end

      def date_query(name)
        value = params[name].presence or return
        Date.strptime(value, "%Y-%m-%d").in_time_zone("UTC")
      rescue Date::Error
        raise ApiError::Validation, "#{name}: must be a date (YYYY-MM-DD)"
      end
    end
  end
end
