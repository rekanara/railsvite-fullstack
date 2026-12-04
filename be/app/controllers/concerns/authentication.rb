# Requires `Authorization: Bearer <access token>` unless a controller opts out
# with `allow_unauthenticated_access`. The caller lands in Current.
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :authenticate!
  end

  class_methods do
    def allow_unauthenticated_access(**options) = skip_before_action(:authenticate!, **options)
  end

  private

  def authenticate!
    token = request.authorization.to_s[/\ABearer (.+)\z/, 1]
    claims = token && AccessToken.decode(token)
    raise ApiError::Unauthorized unless claims
    Current.user_id, Current.role_id, Current.session_id = claims.values_at("sub", "roleId", "sid")
  end

  def current_user = @current_user ||= User.find(Current.user_id)
end
