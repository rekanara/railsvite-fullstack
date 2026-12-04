require "rails_helper"

# Needs MinIO (docker compose up -d minio); skipped when storage isn't configured or reachable.
RSpec.describe "Object storage", type: :request do
  before do
    skip "MINIO_* not configured" unless Rails.configuration.app.storage?
    ObjectStore.instance.ensure_bucket!
  rescue Seahorse::Client::NetworkingError, Aws::Errors::ServiceError => e
    skip "MinIO unreachable: #{e.message}"
  end

  let(:admin) { admin_token }

  it "stores avatars publicly and replaces the old one" do
    upload "/account/avatar", "file", "avatar.png", ApiHelpers::PNG, token: admin
    expect_status 201
    first = data["avatarUrl"]
    expect(first).to include("/avatars/public/")
    upload "/account/avatar", "file", "again.png", ApiHelpers::PNG, token: admin
    expect(data["avatarUrl"]).not_to eq(first)
    api :get, "/auth/me", token: admin
    expect(data["avatarUrl"]).to eq(User.find_by(email: "admin@test.local").avatar_url)

    upload "/account/avatar", "file", "x.svg", "<svg/>", token: admin
    expect_status 400, "INVALID_AVATAR"
  end

  it "keeps attachments private behind signed, expiring URLs" do
    upload "/attachments", "file", "note é.txt", "private", token: admin, type: "text/plain"
    expect_status 201
    expect(data["url"]).to include("X-Amz-Signature", "X-Amz-Expires=3600", "response-content-disposition")
    expect(data).to include("filename" => "note é.txt", "size" => 7)
    id = data["id"]

    api :get, "/attachments", token: admin
    expect(data.map { it["id"] }).to eq([ id ])
    create_user("other@test.local")
    other = login("other@test.local").first
    api :get, "/attachments", token: other
    expect(data).to be_empty
    api :delete, "/attachments/#{id}", token: other
    expect_status 404, "ATTACHMENT_NOT_FOUND"

    api :delete, "/attachments/#{id}", token: admin
    expect_status 204
    upload "/attachments", "file", "empty.txt", "", token: admin
    expect_status 400, "INVALID_ATTACHMENT"
  end

  it "uploads branding and announcement images by magic bytes" do
    upload "/settings/image", "image", "logo.png", ApiHelpers::PNG, token: admin
    expect_status 201
    expect(data["url"]).to include("/branding/public/")
    upload "/settings/image", "image", "logo.png", "GIF89a not really", token: admin
    expect_status 400
    upload "/announcements/image", "image", "cover.png", ApiHelpers::PNG, token: admin
    expect_status 201
    expect(data).to include("key" => start_with("announcements/public/"))
  end
end
