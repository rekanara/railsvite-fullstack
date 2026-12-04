module Api
  module V1
    class SettingsController < ApplicationController
      allow_unauthenticated_access only: :public
      requires_permission "settings.manage", except: :public

      # Branding shown before sign-in.
      def public = render_ok(AppSetting.current.public_json)

      def show = render_ok(AppSetting.current)

      # Replaces the whole document: omitted keys fall back to defaults.
      def update
        body = request.request_parameters
        raise ApiError::Validation, "body: invalid JSON" unless body.is_a?(Hash)
        document = AppSetting::Document.from_json(body).normalize!
        document.validate!
        render_ok AppSetting.replace!(document)
      end

      def image
        file = params[:image]
        raise ApiError::ImageTooLarge if file.respond_to?(:size) && file.size > ObjectStore::MAX_IMAGE_BYTES
        _, url = ObjectStore.put_image(file.respond_to?(:read) ? file.read : nil, "branding")
        render_created url:
      end
    end
  end
end
