require "rails_helper"

RSpec.describe "Health, system and maintenance", type: :request do
  it "answers liveness, readiness and metrics without auth" do
    api :get, "/health/live"
    expect(data).to eq("status" => "ok")
    api :get, "/health/ready"
    expect(data).to include("database" => "up", "status" => "ok")
    api :get, "/metrics"
    expect(response.content_type).to include("text/plain")
    expect(response.body).to include("# TYPE ruby_threads gauge", "db_pool_total_conns")
  end

  it "reports system status to admins" do
    api :get, "/system/status", token: admin_token
    expect_status 200
    expect(data["checks"]["database"]).to include("status" => "up")
    expect(data["integrations"].keys).to match_array(%w[storage push payment mailer])
  end

  describe "cleanup" do
    let(:user) { create_user("u@test.local") }

    before do
      UserToken.create!(user:, purpose: "x", channel: "web", token_digest: SecureRandom.hex, expires_at: 100.days.ago, used_at: 100.days.ago)
      UserToken.create!(user:, purpose: "x", channel: "web", token_digest: SecureRandom.hex, expires_at: 1.day.from_now)
      Notification.create!(user:, kind: "system", title: "t", body: "b", dedupe_key: "old", read_at: 1.year.ago, created_at: 1.year.ago)
      Notification.create!(user:, kind: "system", title: "t", body: "b", dedupe_key: "unread", created_at: 1.year.ago)
    end

    it "purges spent rows on demand and from the daily job" do
      api :post, "/system/maintenance/cleanup", token: admin_token
      expect_status 201
      expect(data["ran"]).to be(true)
      expect(data["deleted"]).to include("userTokens" => 1, "notifications" => 1)
      expect(UserToken.count).to eq(1)
      expect(Notification.pluck(:dedupe_key)).to eq([ "unread" ])
      expect { CleanupJob.perform_now }.not_to raise_error
      expect(YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true).dig("production", "maintenance_cleanup", "class")).to eq("CleanupJob")
    end

    it "skips while another instance holds the advisory lock" do
      # A separate session (the test pool would hand back our own connection).
      c = ActiveRecord::Base.connection_db_config.configuration_hash
      other = PG.connect(host: c[:host], port: c[:port], dbname: c[:database], user: c[:username], password: c[:password])
      other.exec("SELECT pg_advisory_lock(#{Maintenance::LOCK_ID})")
      expect(Maintenance.cleanup).to eq(ran: false, cutoff: nil, deleted: {})
      expect(UserToken.count).to eq(2)
    ensure
      other&.close
    end
  end
end
