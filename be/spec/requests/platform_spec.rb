require "rails_helper"

RSpec.describe "Announcements, notifications, integrations, system", type: :request do
  it "notifies every active user once when an announcement is published" do
    seed_user("admin@test.local", ApiHelpers::ALL)
    seed_user("reader@test.local", [ { resource: "announcements", action: "view" } ])
    admin, = login("admin@test.local")
    reader, = login("reader@test.local")

    api :post, "/announcements", { title: "Draft", content: "Not yet", status: "draft" }, token: admin
    expect_status 201
    draft = data["id"]
    api :get, "/announcements/#{draft}", token: reader
    expect_status 404, "ANNOUNCEMENT_NOT_FOUND"
    api :get, "/announcements/manage/#{draft}", token: admin
    expect_status 200

    api :patch, "/announcements/#{draft}", { status: "published" }, token: admin
    expect_status 200
    api :patch, "/announcements/#{draft}", { title: "Edited" }, token: admin
    expect_status 200
    api :get, "/notifications", token: reader
    expect(data.size).to eq(1)
    expect(body.dig("meta", "unreadCount")).to eq(1)
    api :post, "/notifications/#{data[0]['id']}/read", token: reader
    expect_status 201
    api :post, "/notifications/read-all", token: reader
    expect_status 204
  end

  it "shows an API key's plaintext only once" do
    seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")
    api :post, "/api-keys", { name: "CI" }, token: admin
    expect_status 201
    id, plain = data.values_at("id", "key")
    expect(plain).to start_with("rk_")
    expect(plain.size).to be >= 40
    api :get, "/api-keys", token: admin
    expect(response.body).not_to include(plain)
    api :patch, "/api-keys/#{id}", { isActive: false }, token: admin
    expect_status 200
    api :delete, "/api-keys/#{id}", token: admin
    expect_status 204
  end

  it "processes a signed Midtrans webhook once" do
    seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")
    payload = { order_id: "o1", status_code: "200", gross_amount: "10000.00", transaction_status: "settlement", transaction_id: "t1" }
    payload[:signature_key] = Digest::SHA512.hexdigest("o1" "200" "10000.00" "test-server-key")

    api :post, "/webhooks/midtrans", payload
    expect_status 200
    expect(data["duplicate"]).to be(false)
    api :post, "/webhooks/midtrans", payload
    expect(data["duplicate"]).to be(true)
    api :post, "/webhooks/midtrans", payload.merge(signature_key: "a" * 128)
    expect_status 401, "INVALID_WEBHOOK_SIGNATURE"
    api :get, "/webhooks/events", token: admin
    expect(data.map { it["status"] }).to eq([ "processed" ])
  end

  it "exposes metrics and runs cleanup on demand" do
    user_id, = seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")
    api :get, "/metrics"
    expect_status 200
    expect(response.body).to include("ruby_threads")
    expect(response.content_type).to include("text/plain")

    UserToken.create!(user_id:, purpose: "x", channel: "web", token_digest: SecureRandom.hex(32), expires_at: 100.days.ago, used_at: Time.current)
    api :post, "/system/maintenance/cleanup", token: admin
    expect_status 201
    expect(data["ran"]).to be(true)
    expect(data.dig("deleted", "userTokens")).to be >= 1
  end

  describe "storage", if: Rails.configuration.app.storage? do
    before do
      ObjectStore.instance.ensure_bucket!
    rescue StandardError => e
      skip "MinIO unreachable: #{e.message}"
    end

    it "stores avatars, private attachments and public images" do
      seed_user("admin@test.local", ApiHelpers::ALL)
      admin, = login("admin@test.local")
      png = "\x89PNG\r\n\x1a\n\0\0".b

      upload "/account/avatar", "file", "avatar.png", png, token: admin
      expect_status 201
      expect(data["avatarUrl"]).to include("/avatars/public/")
      upload "/account/avatar", "file", "x.svg", "<svg/>", token: admin
      expect_status 400, "INVALID_AVATAR"

      upload "/attachments", "file", "note.txt", "private", token: admin
      expect_status 201
      expect(data["url"]).to include("X-Amz-Signature")
      api :delete, "/attachments/#{data['id']}", token: admin
      expect_status 204

      upload "/settings/image", "image", "logo.png", png, token: admin
      expect_status 201
      expect(data["url"]).to include("/branding/public/")
      upload "/announcements/image", "image", "cover.png", png, token: admin
      expect_status 201
      expect(data["url"]).to include("/announcements/public/")
    end
  end
end
