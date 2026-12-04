require "rails_helper"

RSpec.describe "RBAC", type: :request do
  it "guards admin routes by permission, self-service by login only" do
    api :get, "/users"
    expect_status 401
    seed_user("none@test.local")
    seed_user("admin@test.local", ApiHelpers::ALL)
    none, = login("none@test.local")
    admin, = login("admin@test.local")

    api :get, "/users", token: none
    expect_status 403, "PERMISSION_NOT_GRANTED"
    expect(body.dig("status", "messageInd")).to eq("Permission tidak diberikan")

    api :get, "/users", token: admin
    expect_status 200
    expect(data.size).to eq(2)
    expect(body["meta"]).to include("total" => 2, "totalPages" => 1, "limit" => 20)

    api :get, "/auth/me", token: none
    expect_status 200
    api :get, "/account/sessions", token: none
    expect_status 200
  end

  describe "scopes" do
    def token_with(scope)
      seed_user("#{scope}@test.local", [ { resource: "audit", action: "view" } ], scope:)
      login("#{scope}@test.local").first
    end

    before do
      AuditLog.create!(action: "x.someone", entity_type: "x", entity_id: "1", actor_id: create_user("someone@test.local").id)
    end

    it "all: sees every row" do
      token = token_with("all")
      api :get, "/audit?action=x.", token: token
      expect_status 200
      expect(data.size).to eq(1)
    end

    it "self: sees only the caller's own rows, in the list and the export" do
      token = token_with("self")
      me = User.find_by(email: "self@test.local")
      AuditLog.create!(action: "x.mine", entity_type: "x", entity_id: "2", actor_id: me.id)
      api :get, "/audit?action=x.", token: token
      expect_status 200
      expect(data.map { it["action"] }).to eq([ "x.mine" ])
      api :get, "/audit/export", token: token
      expect(response.body).to include("x.mine")
      expect(response.body).not_to include("x.someone")
    end

    it "team: denied until a team hierarchy exists" do
      token = token_with("team")
      api :get, "/audit", token: token
      expect_status 403, "TEAM_SCOPE_UNAVAILABLE"
    end

    it "takes a permission change into account at once" do
      token = token_with("all")
      role = Role.find_by(name: "role-all@test.local")
      api :get, "/audit", token: token # warms the cached grants
      expect_status 200
      role.replace_permissions!([])
      api :get, "/audit", token: token
      expect_status 403, "PERMISSION_NOT_GRANTED"
    end
  end

  it "refuses to declare an unknown permission" do
    expect { Class.new(ApplicationController) { requires_permission "rockets.launch" } }
      .to raise_error(ArgumentError, /unknown permission rockets.launch/)
  end
end
