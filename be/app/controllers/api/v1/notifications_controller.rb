module Api
  module V1
    # The caller's inbox.
    class NotificationsController < ApplicationController
      def index
        page, limit, = pagination
        unread_only = query_in(:unreadOnly, %w[true false]) == "true"
        inbox = current_user.notifications
        unread = inbox.unread.count
        rows = (unread_only ? inbox.unread : inbox).newest_first.limit(limit).offset((page - 1) * limit)
        total = unread_only ? unread : inbox.count
        render_page rows.map(&:as_json), total:, page:, limit:, unreadCount: unread
      end

      def read_all
        current_user.notifications.unread.update_all(read_at: Time.current)
        head :no_content
      end

      def read
        notification = current_user.notifications.find_by(id: params[:id]) or raise Notification::NotFound
        notification.update!(read_at: Time.current) unless notification.read_at
        render_created notification
      end
    end
  end
end
