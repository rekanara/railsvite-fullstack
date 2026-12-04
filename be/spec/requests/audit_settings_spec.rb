require "rails_helper"

RSpec.describe "Audit log and settings", type: :request do
  let(:admin) { admin_token }

  describe "audit" do
    let!(:actor) { create_user("actor@test.local") }

    before do
      travel_to(Time.utc(2026, 1, 10, 12)) { AuditLog.create!(action: "user.update", entity_type: "user", entity_id: actor.id, actor_id: nil) }
      travel_to(Time.utc(2026, 2, 10, 12)) { AuditLog.create!(action: "role.create", entity_type: "role", entity_id: "r1", actor_id: actor.id) }
    end

    it "filters by action, actor, user, entity and date range" do
      api :get, "/audit?action=role.", token: admin
      expect(data.map { it["entityId"] }).to eq([ "r1" ])
      api :get, "/audit?actorUserId=#{actor.id}", token: admin
      expect(data.map { it["action"] }).to eq([ "role.create" ])
      api :get, "/audit?userId=#{actor.id}", token: admin # did it, or had it done
      expect(data.map { it["action"] }).to eq(%w[role.create user.update])
      api :get, "/audit?entityType=user&entityId=#{actor.id}", token: admin
      expect(data.size).to eq(1)
      api :get, "/audit?from=2026-01-01&to=2026-01-31", token: admin
      expect(data.map { it["action"] }).to eq([ "user.update" ])
      api :get, "/audit?to=2026-02-10", token: admin # `to` includes the whole day
      expect(data.map { it["action"] }).to include("role.create")
    end

    it "validates filters" do
      api :get, "/audit?from=yesterday", token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :get, "/audit?actorUserId=nope", token: admin
      expect_status 400, "VALIDATION_ERROR"
    end

    it "exports CSV" do
      api :get, "/audit/export?action=role.", token: admin
      expect_status 200
      expect(response.headers["Content-Disposition"]).to include("audit-")
      expect(response.body).to include("createdAt,action,entityType,entityId,actorUserId,before,after", "role.create")
      expect(response.body).not_to include("user.update")
    end

    it "never stores secrets" do
      api :post, "/api-keys", { name: "CI" }, token: admin
      plain = data["key"]
      log = AuditLog.find_by(action: "api_key.create")
      expect(log.after.to_json).not_to include(plain)
      expect(AuditLog.redact("password" => "x", "nested" => [ { "token" => "t", "ok" => 1 } ])).to eq("nested" => [ { "ok" => 1 } ])
    end
  end

  describe "settings" do
    it "starts from defaults and serves public branding without auth" do
      api :get, "/settings/public"
      expect_status 200
      expect(data.keys).to match_array(%w[appName tagline logoUrl bannerUrl supportEmail loginNotice])
      expect(data["appName"]).to eq("Rekanara")
    end

    it "replaces the document, normalising and validating it" do
      current = api(:get, "/settings", token: admin) && data
      api :put, "/settings", current.merge("appName" => " Railsvite ", "currency" => "usd", "supportEmail" => "  ", "address" => "Jl. X"), token: admin
      expect_status 200
      expect(data).to include("appName" => "Railsvite", "currency" => "USD", "supportEmail" => nil)
      expect(api(:get, "/settings/public") && data).not_to have_key("address")
      expect(AuditLog.where(action: "settings.update")).to exist

      api :put, "/settings", { appName: "", currency: "us", maintenanceRetentionDays: 1, logoUrl: "javascript:alert(1)" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      expect(body.dig("error", "detail")).to include("appName", "currency", "maintenanceRetentionDays", "logoUrl")
      api :put, "/settings", "[1]", token: admin
      expect_status 400, "VALIDATION_ERROR"

      api :put, "/settings", {}, token: admin # omitted keys fall back to defaults
      expect(data["appName"]).to eq("Rekanara")
    end

    it "needs settings.manage" do
      seed_user("reader@test.local")
      api :get, "/settings", token: login("reader@test.local").first
      expect_status 403, "PERMISSION_NOT_GRANTED"
    end
  end
end
