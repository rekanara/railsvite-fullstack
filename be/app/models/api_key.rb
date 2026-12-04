# API keys: only a SHA-256 digest is stored; the secret is shown once.
class ApiKey < ApplicationRecord
  NotFound = ApiError.define(:not_found, "API_KEY_NOT_FOUND", "API key not found")

  attr_reader :secret

  normalizes :name, with: -> { it.strip }
  validates :name, length: { in: 1..100 }

  def self.digest(secret) = Secrets.sha256(secret)

  # Verify an incoming key by hashing it.
  def self.authenticate(secret) = where(is_active: true).find_by(key_digest: digest(secret.to_s))

  def self.generate!(name)
    secret = "rk_#{Secrets.token(32)}"
    create!(name:, prefix: secret.first(10), key_digest: digest(secret)).tap { it.instance_variable_set(:@secret, secret) }
  end

  def as_json(*)
    { id:, name:, prefix:, isActive: is_active, lastUsedAt: last_used_at, createdAt: created_at }.tap { it[:key] = secret if secret }
  end
end
