class Notification < ApplicationRecord
  NotFound = ApiError.define(:not_found, "NOTIFICATION_NOT_FOUND", "Notification not found")
  KINDS = %w[system security admin announcement].freeze

  belongs_to :user

  scope :unread, -> { where(read_at: nil) }
  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  def as_json(*) = { id:, type: kind, title:, body:, data:, readAt: read_at, createdAt: created_at }
end
