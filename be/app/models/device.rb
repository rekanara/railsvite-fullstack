# A push (FCM) registration: one token per (user, device).
class Device < ApplicationRecord
  belongs_to :user

  validates :device_id, length: { in: 1..191 }
  validates :token, length: { in: 1..1024 }

  # Moves the token to (user, device_id), removing it from any other owner.
  def self.register!(user, device_id:, token:, info:)
    transaction do
      where(token:).where.not(user_id: user.id, device_id:).delete_all
      upsert({ id: SecureRandom.uuid_v7, user_id: user.id, device_id:, token:, info: },
             unique_by: %i[user_id device_id], update_only: %i[token info])
    end
  end
end
