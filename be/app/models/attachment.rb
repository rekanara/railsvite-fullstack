# A private file owned by a user, handed out only as a signed URL.
class Attachment < ApplicationRecord
  NotFound = ApiError.define(:not_found, "ATTACHMENT_NOT_FOUND", "Attachment not found")
  Invalid = ApiError.define(:bad_request, "INVALID_ATTACHMENT", "Attachment is missing or too large")
  MAX_BYTES = 10_000_000
  SIGNED_TTL = 1.hour
  EXTENSIONS = { "image/jpeg" => "jpg", "image/png" => "png", "image/webp" => "webp", "application/pdf" => "pdf", "text/csv" => "csv" }.freeze

  belongs_to :owner, class_name: "User"

  after_destroy_commit { ObjectStore.instance&.remove(key) }

  # Stores the file first; a failed insert removes it again.
  def self.upload!(owner, file)
    store = ObjectStore.instance or raise ApiError::StorageUnavailable
    content_type = file.content_type.presence || "application/octet-stream"
    ext = EXTENSIONS.fetch(content_type.split(";").first.strip.downcase, "bin")
    key = ObjectStore.key("misc", owner.id, SecureRandom.uuid_v7, ext)
    store.put(key, file.read, content_type)
    create!(owner:, key:, filename: file.original_filename.to_s.first(255), content_type:, size: file.size)
  rescue ActiveRecord::ActiveRecordError
    store&.remove(key) if key
    raise
  end

  def as_json(*)
    url = ObjectStore.instance.signed_url(key, filename:, expires_in: SIGNED_TTL)
    { id:, filename:, contentType: content_type, size:, url:, createdAt: created_at }
  end
end
