# Announcements: drafts, pinning, an optional image, and a push to every
# active user exactly once, when first published.
class Announcement < ApplicationRecord
  NotFound = ApiError.define(:not_found, "ANNOUNCEMENT_NOT_FOUND", "Announcement not found")
  STATUSES = %w[draft published].freeze
  PREVIEW_LENGTH = 140

  belongs_to :author, class_name: "User"

  normalizes :title, :content, with: -> { it.strip }

  validates :title, length: { in: 1..200 }
  validates :content, length: { in: 1..10_000 }
  validates :status, inclusion: { in: STATUSES }
  validates :image_url, length: { maximum: 2048 }, format: { with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}i, message: "must be a URL" }, allow_nil: true

  scope :published, -> { where(status: "published") }
  scope :search, lambda { |term|
    pattern = "%#{sanitize_sql_like(term)}%"
    where("announcements.title ILIKE :p OR announcements.content ILIKE :p", p: pattern)
  }
  scope :feed, -> { order(is_pinned: :desc).order(Arel.sql("published_at DESC NULLS FIRST")).order(created_at: :desc, id: :desc) }

  # Stamped whenever the announcement becomes published (again).
  before_save { self.published_at = Time.current if published? && (new_record? || will_save_change_to_status?) }
  after_commit :broadcast_once, on: %i[create update], if: -> { status == "published" && notified_at.nil? }
  after_commit :remove_replaced_image, on: :update, if: -> { saved_change_to_image_url? }
  after_commit -> { remove_image(image_url) }, on: :destroy

  def published? = status == "published"

  # Flattened whitespace, capped for the push body.
  def preview
    flat = content.split.join(" ")
    flat.size > PREVIEW_LENGTH ? "#{flat[0, PREVIEW_LENGTH - 1]}…" : flat
  end

  def as_json(*)
    {
      id:, title:, content:, imageUrl: image_url, isPinned: is_pinned, status:, publishedAt: published_at,
      notifiedAt: notified_at, authorName: author.full_name || author.email, createdAt: created_at, updatedAt: updated_at
    }
  end

  private

  # Claimed in SQL so two concurrent publishes push exactly once; the fan-out
  # runs in a job. Delivery failures never fail the save.
  def broadcast_once
    now = Time.current
    claimed = self.class.where(id:, notified_at: nil, status: "published").update_all(notified_at: now)
    return if claimed.zero?
    self.notified_at = now
    AnnouncementBroadcastJob.perform_later(id)
  end

  def remove_replaced_image = remove_image(image_url_previously_was)

  # Deletes a file only if we stored it and no other announcement uses it.
  def remove_image(url)
    return if url.blank? || self.class.exists?(image_url: url)
    ObjectStore.remove_owned(url, "announcements")
  end
end
