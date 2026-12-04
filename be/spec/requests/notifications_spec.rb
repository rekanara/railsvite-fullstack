require "rails_helper"

RSpec.describe "Notifications, devices and announcements", type: :request do
  let!(:reader) { create_user("reader@test.local", [ { resource: "announcements", action: "view" } ]) }
  let(:reader_token) { login("reader@test.local").first }

  def notify(ids, key = "k1")
    Notifier.notify(ids, kind: "system", title: "T", body: "B", dedupe_key: key, data: { id: 1 })
  end

  describe "inbox" do
    it "lists, filters unread, marks read one or all" do
      notify([ reader.id ], "a")
      notify([ reader.id ], "b")
      notify([ reader.id ], "a") # same dedupe key: no second row

      api :get, "/notifications", token: reader_token
      expect_status 200
      expect(data.size).to eq(2)
      expect(data.first).to include("type" => "system", "title" => "T", "data" => { "id" => "1" }, "readAt" => nil)
      expect(body.dig("meta", "unreadCount")).to eq(2)

      api :post, "/notifications/#{data.first['id']}/read", token: reader_token
      expect_status 201
      expect(data["readAt"]).to be_present
      api :get, "/notifications?unreadOnly=true", token: reader_token
      expect(data.size).to eq(1)
      expect(body["meta"]).to include("total" => 1, "unreadCount" => 1)

      api :post, "/notifications/read-all", token: reader_token
      expect_status 204
      api :get, "/notifications?unreadOnly=true", token: reader_token
      expect(data).to be_empty
    end

    it "hides other users' notifications" do
      other = create_user("other@test.local")
      notify([ other.id ])
      api :post, "/notifications/#{other.notifications.sole.id}/read", token: reader_token
      expect_status 404, "NOTIFICATION_NOT_FOUND"
    end
  end

  describe "devices and push" do
    let(:push) { double("PushClient", send_to: []) }

    before { allow(PushClient).to receive(:instance).and_return(push) }

    it "registers devices, moving a token to its newest owner" do
      api :post, "/notifications/devices", { deviceId: "d1", token: "tok-1", device: { os: "ios" } }, token: reader_token
      expect_status 204
      api :post, "/notifications/devices", { deviceId: "d1", token: "tok-2" }, token: reader_token
      expect(reader.devices.pluck(:token)).to eq([ "tok-2" ])

      other = create_user("other@test.local")
      api :post, "/notifications/devices", { deviceId: "phone", token: "tok-2" }, token: login("other@test.local").first
      expect(reader.devices.reload).to be_empty
      expect(other.devices.pluck(:token)).to eq([ "tok-2" ])

      api :post, "/notifications/devices", { deviceId: "", token: "" }, token: reader_token
      expect_status 400, "VALIDATION_ERROR"
      api :delete, "/notifications/devices/phone", token: reader_token # someone else's: no-op
      expect(other.devices.count).to eq(1)
    end

    it "pushes only to opted-in, active users and drops dead tokens" do
      opted_out = create_user("quiet@test.local", notification_push_enabled: false)
      inactive = create_user("off@test.local", is_active: false)
      [ reader, opted_out, inactive ].each_with_index { |u, i| u.devices.create!(device_id: "d", token: "t#{i}") }
      allow(push).to receive(:send_to).and_return([ "t0" ])

      notify([ reader.id, opted_out.id, inactive.id ])
      expect(push).to have_received(:send_to).once.with([ "t0" ], hash_including(title: "T", body: "B"))
      expect(Device.pluck(:token)).to match_array(%w[t1 t2])
      expect(Notification.count).to eq(3) # in-app rows still land for everyone
    end

    it "sends no push when push is turned off app-wide, or for a repeat" do
      reader.devices.create!(device_id: "d", token: "t")
      notify([ reader.id ], "once")
      notify([ reader.id ], "once")
      expect(push).to have_received(:send_to).once

      AppSetting.replace!(AppSetting::Document.new(push_notifications_enabled: false))
      notify([ reader.id ], "other")
      expect(push).to have_received(:send_to).once
    end
  end

  describe "announcements" do
    include ActiveJob::TestHelper

    around do |example|
      inline = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      example.run
    ensure
      ActiveJob::Base.queue_adapter = inline
    end

    let(:admin) { admin_token }

    it "fans out exactly once, when first published, in a job" do
      inactive = create_user("off@test.local", is_active: false)
      deleted = create_user("gone@test.local", deleted_at: Time.current)

      api :post, "/announcements", { title: "Draft", content: "Not yet", status: "draft" }, token: admin
      expect_status 201
      id = data["id"]
      expect(enqueued_jobs.map { it["job_class"] }).not_to include("AnnouncementBroadcastJob")

      api :patch, "/announcements/#{id}", { status: "published" }, token: admin
      expect_status 200
      api :patch, "/announcements/#{id}", { title: "Edited" }, token: admin
      api :patch, "/announcements/#{id}", { status: "draft" }, token: admin
      api :patch, "/announcements/#{id}", { status: "published" }, token: admin
      expect(enqueued_jobs.count { it["job_class"] == "AnnouncementBroadcastJob" }).to eq(1)

      perform_enqueued_jobs(only: AnnouncementBroadcastJob)
      AnnouncementBroadcastJob.perform_now(id) # a retry is harmless (dedupe key)
      expect(Notification.where(dedupe_key: "announcement:#{id}").pluck(:user_id)).to match_array(User.kept.where(is_active: true).ids)
      expect(Notification.where(user: [ inactive, deleted ])).to be_empty
      expect(api(:get, "/announcements/manage/#{id}", token: admin) && data["notifiedAt"]).to be_present
    end

    it "shows drafts to managers only, pinned first, with search" do
      api :post, "/announcements", { title: "Draft", content: "Not yet", status: "draft" }, token: admin
      draft = data["id"]
      api :post, "/announcements", { title: "Old news", content: "x" }, token: admin
      api :post, "/announcements", { title: "Pinned", content: "y", isPinned: true }, token: admin

      api :get, "/announcements", token: reader_token
      expect(data.map { it["title"] }).to eq([ "Pinned", "Old news" ])
      api :get, "/announcements?search=old", token: reader_token
      expect(data.map { it["title"] }).to eq([ "Old news" ])
      api :get, "/announcements/#{draft}", token: reader_token
      expect_status 404, "ANNOUNCEMENT_NOT_FOUND"
      api :get, "/announcements/manage?status=draft", token: admin
      expect(data.map { it["title"] }).to eq([ "Draft" ])
      api :get, "/announcements/manage/#{draft}", token: admin
      expect_status 200
      api :post, "/announcements", { title: "x", content: "y" }, token: reader_token
      expect_status 403, "PERMISSION_NOT_GRANTED"
    end

    it "validates, updates and deletes" do
      api :post, "/announcements", { title: "", content: "x", imageUrl: "notaurl", status: "x" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :post, "/announcements", { title: "A", content: "B", imageUrl: "https://cdn.test/a.png" }, token: admin
      id = data["id"]
      api :patch, "/announcements/#{id}", {}, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :patch, "/announcements/#{id}", { imageUrl: nil }, token: admin
      expect(data["imageUrl"]).to be_nil
      api :delete, "/announcements/#{id}", token: admin
      expect_status 204
      api :delete, "/announcements/#{id}", token: admin
      expect_status 404, "ANNOUNCEMENT_NOT_FOUND"
    end
  end
end
