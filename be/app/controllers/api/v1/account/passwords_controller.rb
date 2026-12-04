module Api
  module V1
    module Account
      class PasswordsController < ApplicationController
        # Checks a password, so it shares the login bucket (a stolen access
        # token must not become a fast password oracle).
        throttle :login, to: Rails.configuration.app.login_throttle_limit
        # Checks the current password, then signs out every session.
        def update
          input = validated(currentPassword: { required: true }, newPassword: password_rule)
          raise SignIn::InvalidCredentials unless current_user.password_matches?(input[:currentPassword])

          User.transaction do
            current_user.update!(password: input[:newPassword])
            current_user.revoke_sessions!
          end
          AuditLog.record("account.password.change", "user", current_user.id)
          head :no_content
        end
      end
    end
  end
end
