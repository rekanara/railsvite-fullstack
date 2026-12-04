module Api
  module V1
    # Forgot / reset password. Both answer 204 whatever happens, so they
    # can't be used to probe for accounts.
    class PasswordsController < ApplicationController
      allow_unauthenticated_access
      throttle :login, to: Rails.configuration.app.login_throttle_limit

      def forgot
        input = validated(email: { required: true, email: true }, channel: { in: %w[web mobile] })
        PasswordReset.request(input[:email], channel: input[:channel] || UserToken::WEB)
        head :no_content
      end

      def reset
        channel = validated(channel: { required: true, in: %w[web mobile] })[:channel]
        rules = { newPassword: password_rule }
        if channel == "web"
          rules[:token] = { required: true, length: 32..256 }
        else
          rules.merge!(email: { required: true, email: true }, otp: { required: true, format: ParamValidation::SIX_DIGITS })
        end
        input = validated(**rules)
        PasswordReset.reset(channel:, new_password: input[:newPassword], token: input[:token], email: input[:email], otp: input[:otp])
        head :no_content
      end
    end
  end
end
