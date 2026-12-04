# Single-use 2FA recovery codes, stored as SHA-256 digests.
class BackupCode < ApplicationRecord
  COUNT = 10

  belongs_to :user

  scope :unused, -> { where(used_at: nil) }

  def self.digest(code) = Secrets.sha256(code.to_s.strip.downcase)

  # Replaces every code and returns the new plaintext codes (shown once).
  def self.regenerate!(user)
    codes = Array.new(COUNT) { "#{Secrets.digits(5)}-#{Secrets.digits(5)}" }
    transaction do
      where(user:).delete_all
      insert_all!(codes.map { { id: SecureRandom.uuid_v7, user_id: user.id, code_digest: digest(it) } })
    end
    codes
  end

  # Compare-and-set: true once per code.
  def self.redeem(user, code)
    record = unused.find_by(user:, code_digest: digest(code))
    record.present? && unused.where(id: record.id).update_all(used_at: Time.current) == 1
  end
end
