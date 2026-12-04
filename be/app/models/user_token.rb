# One-time tokens: a web link token (password reset, invite, email verify,
# 2FA challenge) or a 6-digit mobile code (password reset).
class UserToken < ApplicationRecord
  InvalidToken = ApiError.define(:bad_request, "INVALID_TOKEN", "Token is invalid or expired")

  TWO_FACTOR = "two_factor"
  PASSWORD_RESET = "password_reset"
  INVITE = "invite"
  EMAIL_VERIFY = "email_verify"
  WEB = "web"
  MOBILE = "mobile"

  belongs_to :user

  scope :usable, -> { where(used_at: nil).where("expires_at > ?", Time.current) }

  class << self
    # Stores a new link token (invalidating older ones of the purpose) and
    # returns the raw token for the link.
    def issue_link!(user, purpose, ttl)
      raw = Secrets.token(32)
      replace!(user, purpose, WEB, Secrets.digest(raw), ttl)
      raw
    end

    # Same for a 6-digit mobile code, bound to the user in its digest.
    def issue_code!(user, purpose, ttl)
      code = Secrets.digits(6)
      replace!(user, purpose, MOBILE, code_digest(user.id, code), ttl)
      code
    end

    def find_link(purpose, raw)
      usable.where(attempts: ...Policy::MAX_CODE_ATTEMPTS).find_by(purpose:, token_digest: Secrets.digest(raw.to_s))
    end

    # Checks a mobile code; every miss counts toward MAX_CODE_ATTEMPTS.
    def match_code(user, purpose, code)
      token = usable.where(user:, purpose:, channel: MOBILE).where(attempts: ...Policy::MAX_CODE_ATTEMPTS)
        .order(created_at: :desc).first
      return unless token
      return token if Secrets.secure_compare(token.token_digest, code_digest(user.id, code))

      token.increment!(:attempts)
      nil
    end

    private

    def code_digest(user_id, code) = Secrets.digest("#{user_id}:#{code}")

    def replace!(user, purpose, channel, digest, ttl)
      transaction do
        where(user:, purpose:, channel:, used_at: nil).update_all(used_at: Time.current)
        create!(user:, purpose:, channel:, token_digest: digest, expires_at: ttl.from_now)
      end
    end
  end

  # A wrong code against this token (2FA challenge); MAX_CODE_ATTEMPTS burns it.
  def miss! = self.class.update_counters(id, attempts: 1)

  # Compare-and-set: false when someone else used it first.
  def use! = self.class.where(id:, used_at: nil).update_all(used_at: Time.current) == 1
end
