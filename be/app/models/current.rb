# The caller of the current request, set by the Authentication concern.
class Current < ActiveSupport::CurrentAttributes
  attribute :user_id, :role_id, :session_id
  attribute :scope # resolved by `requires_permission`: { kind: "all" | "self" | "team", user_id: }
end
