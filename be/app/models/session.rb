# A session is one sign-in: a family of rotating refresh tokens. Replaying a
# used refresh token revokes the whole family.
class Session < ApplicationRecord
  InvalidRefresh = ApiError.define(:unauthorized, "INVALID_REFRESH_TOKEN", "Refresh token is invalid or expired")
  ReuseDetected = ApiError.define(:unauthorized, "REFRESH_TOKEN_REUSE_DETECTED", "Refresh token reuse detected; session revoked")
  NotFound = ApiError.define(:not_found, "SESSION_NOT_FOUND", "Session not found")

  belongs_to :user
  has_many :refresh_tokens, dependent: :delete_all

  scope :active, -> { where(revoked_at: nil) }

  # Opens a session and returns [session, raw refresh token].
  def self.start!(user, user_agent:, ip:)
    transaction do
      session = create!(user:, user_agent: user_agent.to_s.first(512).presence, ip_address: ip.presence)
      raw = session.issue_refresh_token!
      user.update_column(:last_login_at, Time.current)
      [ session, raw ]
    end
  end

  # Rotates a refresh token in one transaction and returns [session, raw].
  # A replayed token revokes the family; the revocation commits before the
  # error is raised.
  def self.rotate!(raw)
    failure = nil
    result = transaction do
      token = RefreshToken.includes(session: :user).find_by(token_digest: Secrets.digest(raw))
      raise InvalidRefresh unless token

      session = token.session
      if token.used_at
        session.revoke!
        failure = ReuseDetected
        next
      end
      raise InvalidRefresh if token.expires_at.past? || session.revoked_at
      unless session.user.is_active
        session.revoke!
        failure = InvalidRefresh
        next
      end

      next_raw = Secrets.token(48)
      # Compare-and-set: of two concurrent refreshes with one token, one wins.
      claimed = RefreshToken.where(id: token.id, used_at: nil)
        .update_all(used_at: Time.current, replaced_by_digest: Secrets.digest(next_raw))
      if claimed.zero?
        session.revoke!
        failure = ReuseDetected
        next
      end
      session.refresh_tokens.create!(token_digest: Secrets.digest(next_raw), expires_at: Policy::REFRESH_TOKEN_TTL.from_now)
      [ session, next_raw ]
    end
    raise failure if failure
    result
  end

  # Revokes the token's session. Unknown tokens are ignored (idempotent).
  def self.revoke_by_refresh_token(raw)
    RefreshToken.find_by(token_digest: Secrets.digest(raw))&.session&.revoke!
  end

  # Active sessions with the time their newest live token was issued.
  def self.listing_for(user_id)
    active.where(user_id:).order(created_at: :desc)
      .joins(<<~SQL).select("sessions.*, t.created_at AS last_used_at")
        JOIN LATERAL (
          SELECT rt.created_at FROM refresh_tokens rt
          WHERE rt.session_id = sessions.id AND rt.used_at IS NULL AND rt.expires_at > now()
          ORDER BY rt.created_at DESC LIMIT 1
        ) t ON true
      SQL
  end

  def issue_refresh_token!
    raw = Secrets.token(48)
    refresh_tokens.create!(token_digest: Secrets.digest(raw), expires_at: Policy::REFRESH_TOKEN_TTL.from_now)
    raw
  end

  def revoke! = self.class.where(id:, revoked_at: nil).update_all(revoked_at: Time.current)

  def as_json(options = {})
    { id:, userAgent: user_agent, ipAddress: ip_address, createdAt: created_at, lastUsedAt: self[:last_used_at], current: id == options[:current_id] }
  end
end
