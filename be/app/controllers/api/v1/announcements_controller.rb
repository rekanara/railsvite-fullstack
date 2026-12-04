module Api
  module V1
    # Readers (announcements.view) see published ones; managers see drafts too.
    class AnnouncementsController < ApplicationController
      requires_permission "announcements.view", only: %i[index show]
      requires_permission "announcements.manage", except: %i[index show]

      def index = list(Announcement.published)

      def manage_index = list(Announcement.all, status: query_in(:status, Announcement::STATUSES))

      def show = render_ok(find(Announcement.published))
      def manage_show = render_ok(find(Announcement.all))

      def image
        file = params[:image]
        raise ApiError::ImageTooLarge if file.respond_to?(:size) && file.size > ObjectStore::MAX_IMAGE_BYTES
        key, url = ObjectStore.put_image(file.respond_to?(:read) ? file.read : nil, "announcements")
        render_created key:, url:
      end

      def create
        input = validated(**fields.merge(title: { required: true }, content: { required: true }))
        announcement = Announcement.create!(
          title: input[:title], content: input[:content], image_url: input[:imageUrl], is_pinned: input[:isPinned] || false,
          status: input[:status] || "published", author_id: Current.user_id
        )
        AuditLog.record("announcement.create", "announcement", announcement.id, after: announcement.as_json)
        render_created announcement
      end

      # An omitted field stays untouched; imageUrl: null clears the image.
      def update
        input = validated(**fields)
        raise ApiError::Validation, "body: Nothing to update" if input.empty?
        announcement = find(Announcement.all)
        changes = { title: input[:title], content: input[:content], is_pinned: input[:isPinned], status: input[:status] }.compact
        changes[:image_url] = input[:imageUrl] if input.key?(:imageUrl)
        announcement.update!(changes)
        AuditLog.record("announcement.update", "announcement", announcement.id, after: announcement.as_json)
        render_ok announcement
      end

      def destroy
        announcement = find(Announcement.all)
        announcement.destroy!
        AuditLog.record("announcement.delete", "announcement", announcement.id)
        head :no_content
      end

      private

      def fields
        { title: { type: :string }, content: { type: :string }, imageUrl: { url: true, length: 1..2048 },
          isPinned: { type: :boolean }, status: { in: Announcement::STATUSES } }
      end

      def list(scope, status: nil)
        page, limit, search = pagination
        scope = scope.where(status:) if status
        scope = scope.search(search) if search
        rows = scope.includes(:author).feed.limit(limit).offset((page - 1) * limit)
        render_page rows.map(&:as_json), total: scope.count, page:, limit:
      end

      def find(scope) = scope.includes(:author).find_by(id: uuid_param) || raise(Announcement::NotFound)
    end
  end
end
