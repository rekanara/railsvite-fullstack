# Short-lived HS256 JWT carried as `Authorization: Bearer`.
# Claims: sub (user id), roleId, sid (session id), iat, exp.
module AccessToken
  module_function

  def issue(user, session_id)
    now = Time.current.to_i
    payload = { sub: user.id, roleId: user.role_id, sid: session_id, iat: now, exp: now + Policy::ACCESS_TOKEN_TTL.to_i }
    JWT.encode(payload, secret, "HS256")
  end

  def expires_in = Policy::ACCESS_TOKEN_TTL.to_i

  # Returns the claims, or nil when the token is invalid or expired.
  def decode(token)
    claims, = JWT.decode(token, secret, true, algorithm: "HS256", required_claims: %w[exp sub])
    claims
  rescue JWT::DecodeError
    nil
  end

  def secret = Rails.configuration.app.jwt_secret
end
