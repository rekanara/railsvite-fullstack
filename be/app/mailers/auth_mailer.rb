class AuthMailer < ApplicationMailer
  def password_reset_code(to, code)
    expires = Policy.humanize(Policy::PASSWORD_RESET_CODE_TTL)
    branded_mail to:, subject: "Your password reset code",
      text: "Your password reset code is #{code}. It expires in #{expires}.",
      preheader: "Your code is #{code}.", heading: "Your password reset code",
      paragraphs: [ "Enter this code in the app to reset your password." ], code:,
      note: "This code expires in #{expires}. If you didn't request it, you can ignore this email; your password stays the same."
  end

  def password_reset_link(to, token)
    link = web_link("/reset-password", token)
    expires = Policy.humanize(Policy::PASSWORD_RESET_LINK_TTL)
    branded_mail to:, subject: "Reset your password",
      text: "Open this link to reset your password: #{link}\n\nThis link expires in #{expires}.",
      preheader: "Reset your password.", heading: "Reset your password",
      paragraphs: [ "We received a request to reset your password. Use the button below to choose a new one." ],
      button_text: "Reset password", button_url: link,
      note: "This link expires in #{expires}. If you didn't request it, you can ignore this email; your password stays the same."
  end

  def invite(to, token)
    link = web_link("/accept-invite", token)
    expires = Policy.humanize(Policy::INVITE_TTL)
    branded_mail to:, subject: "You have been invited",
      text: "Set your password to activate your account: #{link}\n\nThis link expires in #{expires}.",
      preheader: "Set your password to activate your account.", heading: "You have been invited",
      paragraphs: [ "An account has been created for you. Set your password to activate it and sign in." ],
      button_text: "Set your password", button_url: link,
      note: "This link expires in #{expires}. If you weren't expecting this invite, you can ignore this email."
  end

  def verify_email(to, token)
    link = web_link("/verify-email", token)
    expires = Policy.humanize(Policy::EMAIL_VERIFICATION_TTL)
    branded_mail to:, subject: "Verify your email",
      text: "Confirm your email address: #{link}\n\nThis link expires in #{expires}.",
      preheader: "Confirm your email address.", heading: "Verify your email",
      paragraphs: [ "Confirm that this is your email address to finish securing your account." ],
      button_text: "Verify email", button_url: link,
      note: "This link expires in #{expires}. If you didn't request this, you can ignore this email."
  end
end
