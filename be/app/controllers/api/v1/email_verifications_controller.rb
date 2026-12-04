module Api
  module V1
    # POST /account/verify-email mails the link; POST /auth/verify-email
    # (public) confirms it.
    class EmailVerificationsController < ApplicationController
      allow_unauthenticated_access only: :confirm
      throttle :login, to: Rails.configuration.app.login_throttle_limit, only: :confirm

      def create
        current_user.send_email_verification!
        head :no_content
      end

      def confirm
        User.verify_email!(validated(token: { required: true, length: 32..256 })[:token])
        head :no_content
      end
    end
  end
end
