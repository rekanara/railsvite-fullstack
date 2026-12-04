# Sends a freshly published announcement to every active user.
class AnnouncementBroadcastJob < ApplicationJob
  def perform(announcement_id)
    announcement = Announcement.find_by(id: announcement_id) or return
    Notifier.notify_all_active(
      kind: "announcement", title: announcement.title, body: announcement.preview,
      data: { modules: "announcement", id: announcement.id }, dedupe_key: "announcement:#{announcement.id}",
      image_url: announcement.image_url
    )
  end
end
