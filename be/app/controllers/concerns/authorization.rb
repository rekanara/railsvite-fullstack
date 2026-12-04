# Role-based access: a controller names the permission each action needs.
#
#   requires_permission "users.manage"
#   requires_permission "announcements.view", only: %i[index show]
#
# An unknown permission raises when the class loads, so an undeclared
# permission can't ship. The resolved scope lands in Current.scope.
module Authorization
  extend ActiveSupport::Concern

  class_methods do
    def requires_permission(key, **options)
      resource, action = key.split(".", 2)
      raise ArgumentError, "unknown permission #{key} (add it to Policy::PERMISSIONS)" unless Policy.known?(resource, action)
      before_action(**options) { authorize!(resource, action) }
    end
  end

  private

  def authorize!(resource, action)
    raise ApiError::NotAuthenticated unless Current.user_id
    grant = Role.grants_for(Current.role_id).find { it[:resource] == resource && it[:action] == action }
    raise Role::PermissionNotGranted.new(message: "Permission not granted: #{resource}.#{action}") unless grant

    Current.scope =
      case grant[:scope]
      when "all" then { kind: "all" }
      when "team" then raise Role::TeamScopeUnavailable # no team hierarchy yet
      else { kind: "self", user_id: Current.user_id }
      end
  end
end
