# A grant: resource.action at a scope (self | team | all).
class RolePermission < ApplicationRecord
  belongs_to :role

  validates :scope, inclusion: { in: Policy::SCOPES }
  validate { errors.add(:permissions, "unknown resource/action/scope") unless Policy.known?(resource, action) }

  def key = "#{resource}.#{action}"
  def as_json(*) = { resource:, action:, scope: }
end
