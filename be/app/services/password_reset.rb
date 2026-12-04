# Forgot / reset password, by web link or by a 6-digit code for mobile apps.
module PasswordReset
  module_function

  # Mails a link (web) or a code (mobile). Unknown emails are silently
  # ignored, and the mail goes out from a job, so neither status nor latency
  # tells registered emails apart.
  def request(email, channel: UserToken::WEB)
    user = User.find_by(email: email.to_s.strip.downcase)
    return unless user&.can_authenticate?

    if channel == UserToken::MOBILE
      code = UserToken.issue_code!(user, UserToken::PASSWORD_RESET, Policy::PASSWORD_RESET_CODE_TTL)
      AuthMailer.password_reset_code(user.email, code).deliver_later
    else
      token = UserToken.issue_link!(user, UserToken::PASSWORD_RESET, Policy::PASSWORD_RESET_LINK_TTL)
      AuthMailer.password_reset_link(user.email, token).deliver_later
    end
  end

  # Applies the new password and signs out every session. An invalid token
  # or code is silently ignored (no account probing).
  def reset(channel:, new_password:, token: nil, email: nil, otp: nil)
    record =
      if channel == UserToken::WEB
        UserToken.find_link(UserToken::PASSWORD_RESET, token)
      elsif (user = User.find_by(email: email.to_s.strip.downcase))
        UserToken.match_code(user, UserToken::PASSWORD_RESET, otp)
      end
    return unless record

    ApplicationRecord.transaction do
      next unless record.use!
      record.user.update!(password: new_password)
      record.user.revoke_sessions!
    end
  end
end
