require "rails_helper"

RSpec.describe "Users and RBAC", type: :request do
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

  it "keeps user invariants and audits deletes" do
    admin_id, role_id = seed_user("admin@test.local", ApiHelpers::ALL)
    other_id, = seed_user("other@test.local")
    admin, = login("admin@test.local")
    _, other_refresh = login("other@test.local")

    api :patch, "/users/#{admin_id}", { isActive: false }, token: admin
    expect_status 403, "CANNOT_MODIFY_SELF"
    api :delete, "/users/#{admin_id}", token: admin
    expect_status 403, "CANNOT_MODIFY_SELF"

    api :delete, "/users/#{other_id}", token: admin
    expect_status 200
    expect(data["deletedAt"]).to be_present
    expect(data["isActive"]).to be(false)
    refresh_with(other_refresh)
    expect_status 401, "INVALID_REFRESH_TOKEN"
    expect(api(:get, "/users", token: admin) && data.size).to eq(1)
    expect(api(:get, "/users?deleted=true", token: admin) && data.size).to eq(1)
    api :post, "/users/#{other_id}/restore", token: admin
    expect_status 201

    api :post, "/users/bulk", { ids: [ other_id, admin_id ], action: "deactivate" }, token: admin
    expect_status 200
    expect(data["succeeded"].size).to eq(1)
    expect(data["failed"].size).to eq(1)

    api :put, "/roles/#{role_id}/permissions", { permissions: [] }, token: admin
    expect_status 409, "LAST_PERMISSION_HOLDER"

    api :get, "/audit?action=user.delete", token: admin
    expect_status 200
    expect(data.map { it["entityId"] }).to eq([ other_id ])
  end

  it "exports CSV/XLSX and imports CSV with a preview" do
    seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")

    api :get, "/users/export?format=csv", token: admin
    expect_status 200
    expect(response.body).to include("admin@test.local")
    expect(response.headers["Content-Disposition"]).to start_with("attachment")
    api :get, "/users/export?format=xlsx", token: admin
    expect(response.body).to start_with("PK")

    csv = "email,fullName,role\nok@test.local,Ok,role-admin@test.local\nbad,Bad,nope\n"
    upload "/users/import/preview", "file", "u.csv", csv, token: admin, type: "text/csv"
    expect_status 200
    expect(data.size).to eq(2)
    expect(data[0]["errors"]).to be_empty
    expect(data[1]["errors"]).not_to be_empty
    upload "/users/import", "file", "u.csv", csv, token: admin, type: "text/csv"
    expect_status 201
    expect(data["created"]).to eq(1)
  end

  it "manages roles and settings" do
    seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")

    api :get, "/settings/public"
    expect(data["appName"]).to eq("Rekanara")
    current = api(:get, "/settings", token: admin) && data
    api :put, "/settings", current.merge("appName" => "Railsvite", "supportEmail" => "  "), token: admin
    expect_status 200
    expect(api(:get, "/settings/public") && data["appName"]).to eq("Railsvite")

    api :post, "/roles", { name: "Editor" }, token: admin
    expect_status 201
    id = data["id"]
    api :post, "/roles", { name: "Editor" }, token: admin
    expect_status 409, "ROLE_NAME_TAKEN"
    api :put, "/roles/#{id}/permissions", { permissions: [ { resource: "audit", action: "view", scope: "all" } ] }, token: admin
    expect_status 200
    api :put, "/roles/#{id}/permissions", { permissions: [ { resource: "audit", action: "nope", scope: "all" } ] }, token: admin
    expect_status 400, "VALIDATION_ERROR"
    api :delete, "/roles/#{id}", token: admin
    expect_status 200
    api :get, "/permissions", token: admin
    expect_status 200
  end
end
