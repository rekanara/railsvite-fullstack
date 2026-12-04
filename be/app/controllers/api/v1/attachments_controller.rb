module Api
  module V1
    # The caller's private files, handed out as signed URLs.
    class AttachmentsController < ApplicationController
      def index
        return render_ok([]) unless ObjectStore.enabled?
        render_ok current_user.attachments.order(created_at: :desc).limit(50).map(&:as_json)
      end

      def create
        raise ApiError::StorageUnavailable unless ObjectStore.enabled?
        file = params[:file]
        raise Attachment::Invalid unless file.respond_to?(:read) && file.size.between?(1, Attachment::MAX_BYTES)
        render_created Attachment.upload!(current_user, file)
      end

      def destroy
        attachment = current_user.attachments.find_by(id: uuid_param) or raise Attachment::NotFound
        attachment.destroy!
        head :no_content
      end
    end
  end
end
