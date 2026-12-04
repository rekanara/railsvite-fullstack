module Api
  module V1
    class InvitationsController < ApplicationController
      allow_unauthenticated_access
      throttle :login, to: Rails.configuration.app.login_throttle_limit

      def accept
        input = validated(token: { required: true, length: 32..256 }, fullName: { required: true, trim: true, length: 1..100 },
                          password: password_rule)
        User.accept_invite!(input[:token], full_name: input[:fullName], password: input[:password])
        head :no_content
      end
    end
  end
end
