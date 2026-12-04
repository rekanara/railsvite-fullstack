# Password sign-in and the two-factor challenge that may follow it.
# Each step returns a Result: either a new session or a 2FA challenge.
class SignIn
  InvalidCredentials = ApiError.define(:unauthorized, "INVALID_CREDENTIALS", "Email or password is incorrect")

  Result = Data.define(:user, :session, :refresh_token, :challenge, :backup_codes) do
    def challenge? = challenge.present?
    def access_token = AccessToken.issue(user, session.id)
  end

  def initialize(user_agent:, ip:)
    @user_agent = user_agent
    @ip = ip
  end

  def with_password(email, password)
    user = User.find_by(email: email.to_s.strip.downcase)
    unless user&.can_authenticate?
      User.burn_password(password) # same cost as a real miss
      raise InvalidCredentials
    end
    raise InvalidCredentials unless user.password_matches?(password)

    two_factor = user.two_factor
    return challenge(user, two_factor) if user.role.require_two_factor || two_factor&.enabled?

    start(user)
  end

  # Completes a challenge with a TOTP code. First-time setup enables 2FA and
  # returns the backup codes once.
  def with_totp(challenge_token, code)
    token = UserToken.find_link(UserToken::TWO_FACTOR, challenge_token) or raise TwoFactor::InvalidCode
    two_factor = token.user.two_factor
    unless two_factor&.verify(code)
      token.miss!
      raise TwoFactor::InvalidCode
    end

    first_time = !two_factor.enabled?
    codes = ApplicationRecord.transaction do
      raise TwoFactor::InvalidCode unless token.use!
      two_factor.enable!
      BackupCode.regenerate!(token.user) if first_time
    end
    start(token.user, backup_codes: codes)
  end

  # Completes a challenge with a single-use backup code.
  def with_backup_code(challenge_token, code)
    token = UserToken.find_link(UserToken::TWO_FACTOR, challenge_token) or raise TwoFactor::InvalidCode
    raise TwoFactor::InvalidCode unless token.user.two_factor&.enabled?

    # false: wrong code (counts as a miss); nil: the challenge was used meanwhile.
    redeemed = ApplicationRecord.transaction do
      BackupCode.redeem(token.user, code) && (token.use! || raise(ActiveRecord::Rollback))
    end
    token.miss! if redeemed == false
    raise TwoFactor::InvalidCode unless redeemed
    start(token.user)
  end

  private

  def start(user, backup_codes: nil)
    user.reload
    raise InvalidCredentials unless user.can_authenticate?

    session, refresh_token = Session.start!(user, user_agent: @user_agent, ip: @ip)
    Result.new(user:, session:, refresh_token:, challenge: nil, backup_codes:)
  end

  # A role that requires 2FA, with nothing enrolled yet, gets the setup
  # secret along with the challenge.
  def challenge(user, two_factor)
    payload = { challengeToken: nil, setupRequired: !two_factor&.enabled? }
    if payload[:setupRequired]
      two_factor ||= TwoFactor.enroll!(user)
      payload.merge!(manualKey: two_factor.secret, otpauthUrl: two_factor.provisioning_uri)
    end
    payload[:challengeToken] = UserToken.issue_link!(user, UserToken::TWO_FACTOR, Policy::TWO_FACTOR_CHALLENGE_TTL)
    Result.new(user:, session: nil, refresh_token: nil, challenge: payload, backup_codes: nil)
  end
end
