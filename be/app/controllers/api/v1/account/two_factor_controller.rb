module Api
  module V1
    module Account
      # Account-initiated 2FA: status, enrolment, backup codes, reset/disable.
      class TwoFactorController < ApplicationController
        # These check a password or a TOTP code: same bucket as login.
        throttle :login, to: Rails.configuration.app.login_throttle_limit, only: %i[enable backup_codes reset disable]
        def show
          two_factor = current_user.two_factor
          enabled = two_factor&.enabled? || false
          render_ok(
            enabled:, required: current_user.role.require_two_factor, enabledAt: (two_factor.enabled_at if enabled),
            backupCodesRemaining: current_user.backup_codes.unused.count
          )
        end

        # Starts enrolment; inactive until `enable` confirms a code.
        def setup
          raise TwoFactor::AlreadyEnabled if current_user.two_factor&.enabled?
          two_factor = TwoFactor.enroll!(current_user)
          render_ok manualKey: two_factor.secret, otpauthUrl: two_factor.provisioning_uri
        end

        def enable
          code = validated(code: { required: true, format: ParamValidation::SIX_DIGITS })[:code]
          two_factor = current_user.two_factor
          raise TwoFactor::InvalidCode if two_factor.nil? || two_factor.enabled? || !two_factor.verify(code)

          codes = TwoFactor.transaction do
            two_factor.enable!
            BackupCode.regenerate!(current_user)
          end
          AuditLog.record("account.two_factor.enable", "user", current_user.id)
          render_ok backupCodes: codes
        end

        def backup_codes
          check_password!
          raise TwoFactor::NotEnabled unless current_user.two_factor&.enabled?
          codes = BackupCode.regenerate!(current_user)
          AuditLog.record("account.two_factor.backup_codes", "user", current_user.id)
          render_ok backupCodes: codes
        end

        def reset = wipe(disable: false)

        # Like reset, but refused while the role requires 2FA.
        def disable = wipe(disable: true)

        private

        def check_password!
          password = validated(currentPassword: { required: true })[:currentPassword]
          raise SignIn::InvalidCredentials unless current_user.password_matches?(password)
        end

        # Drops the secret and codes and signs out the other sessions.
        def wipe(disable:)
          password = validated(currentPassword: { required: true })[:currentPassword]
          raise TwoFactor::Required if disable && current_user.role.require_two_factor
          raise SignIn::InvalidCredentials unless current_user.password_matches?(password)

          User.transaction do
            current_user.two_factor&.destroy!
            current_user.backup_codes.delete_all
            current_user.revoke_sessions!(except: Current.session_id)
          end
          AuditLog.record("account.two_factor.#{disable ? 'disable' : 'reset'}", "user", current_user.id)
          head :no_content
        end
      end
    end
  end
end
