module Api
  module V1
    module Account
      class AvatarsController < ApplicationController
        Invalid = ApiError.define(:bad_request, "INVALID_AVATAR", "Avatar must be an image up to 2MB")
        MAX_BYTES = 2_000_000

        # Stores the new image first, so a failed upload never loses the old one.
        def create
          raise ApiError::StorageUnavailable unless ObjectStore.enabled?
          file = params[:file]
          raise Invalid if file.respond_to?(:size) && file.size > MAX_BYTES

          begin
            key, url = ObjectStore.put_image(file.respond_to?(:read) ? file.read : nil, "avatars", current_user.id)
          rescue ApiError::ImageRequired, ApiError::InvalidImage
            raise Invalid
          end
          previous = current_user.avatar_key
          current_user.update!(avatar_key: key)
          ObjectStore.instance.remove(previous) if previous && previous != key
          AuditLog.record("account.avatar.update", "user", current_user.id, after: { avatarUrl: url })
          render_created avatarUrl: url
        end
      end
    end
  end
end
