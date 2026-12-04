require "rails_helper"

RSpec.describe "Users and roles", type: :request do
  let!(:admin_id) { seed_user("admin@test.local", ApiHelpers::ALL).first }
  let(:role_id) { User.find(admin_id).role_id }
  let(:admin) { login("admin@test.local").first }

  describe "list" do
    before do
      create_user("zed@test.local", full_name: "Zed")
      create_user("amy@test.local", full_name: "Amy", is_active: false)
      create_user("gone@test.local", deleted_at: Time.current, is_active: false)
    end

    it "filters, searches, sorts and paginates" do
      api :get, "/users?sort=email&order=asc", token: admin
      expect(data.map { it["email"] }).to eq(%w[admin@test.local amy@test.local zed@test.local])
      api :get, "/users?isActive=false", token: admin
      expect(data.map { it["email"] }).to eq(%w[amy@test.local])
      api :get, "/users?search=ZE", token: admin
      expect(data.map { it["email"] }).to eq(%w[zed@test.local])
      api :get, "/users?deleted=true", token: admin
      expect(data.map { it["email"] }).to eq(%w[gone@test.local])
      api :get, "/users?roleId=#{role_id}", token: admin
      expect(data.map { it["email"] }).to eq(%w[admin@test.local])
      api :get, "/users?page=2&limit=2&sort=email&order=asc", token: admin
      expect(data.map { it["email"] }).to eq(%w[zed@test.local])
      expect(body["meta"]).to eq("total" => 3, "page" => 2, "limit" => 2, "totalPages" => 2)
    end

    it "validates query params" do
      api :get, "/users?sort=nope", token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :get, "/users?limit=500", token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :get, "/users?roleId=abc", token: admin
      expect_status 400, "VALIDATION_ERROR"
    end
  end

  describe "create, show, update" do
    it "creates an active user with a password, without an invite" do
      api :post, "/users", { email: "p@test.local", fullName: "P", roleId: role_id, password: "Password123!" }, token: admin
      expect_status 201
      expect(data).to include("invited" => false, "isActive" => true, "roleName" => "role-admin@test.local")
      expect(mails).to be_empty
      api :get, "/users/#{data['id']}", token: admin
      expect_status 200
    end

    it "rejects bad input" do
      api :post, "/users", { email: "q@test.local", fullName: "Q", roleId: SecureRandom.uuid }, token: admin
      expect_status 400, "INVALID_ROLE"
      api :post, "/users", { email: "bad", fullName: "", roleId: "x" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      expect(body.dig("error", "detail")).to include("email", "fullName", "roleId")
      api :get, "/users/#{SecureRandom.uuid}", token: admin
      expect_status 404, "USER_NOT_FOUND"
      api :get, "/users/abc", token: admin
      expect_status 400, "VALIDATION_ERROR"
    end

    it "signs a user out when their role changes or they are deactivated" do
      other = create_user("other@test.local")
      _, refresh = login("other@test.local")
      api :patch, "/users/#{other.id}", { fullName: "Renamed" }, token: admin
      expect_status 200
      refresh_with(refresh)
      expect_status 200
      refresh = refresh_cookie

      api :patch, "/users/#{other.id}", { roleId: role_id }, token: admin
      expect_status 200
      expect(data["roleId"]).to eq(role_id)
      refresh_with(refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"
    end

    it "resets a password for the user and signs them out" do
      other = create_user("other@test.local")
      _, refresh = login("other@test.local")
      api :post, "/users/#{other.id}/reset-password", { password: "Changed123!" }, token: admin
      expect_status 204
      refresh_with(refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"
      login("other@test.local", "Changed123!")
    end
  end

  describe "invariants, soft delete and restore" do
    it "keeps admins from locking themselves out and audits deletes" do
      other_id, = seed_user("other@test.local")
      _, other_refresh = login("other@test.local")

      api :patch, "/users/#{admin_id}", { isActive: false }, token: admin
      expect_status 403, "CANNOT_MODIFY_SELF"
      api :delete, "/users/#{admin_id}", token: admin
      expect_status 403, "CANNOT_MODIFY_SELF"

      api :delete, "/users/#{other_id}", token: admin
      expect_status 200
      expect(data).to include("isActive" => false, "deletedAt" => be_present)
      refresh_with(other_refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"
      api :delete, "/users/#{other_id}", token: admin
      expect_status 200
      api :patch, "/users/#{other_id}", { fullName: "X" }, token: admin
      expect_status 409, "USER_DELETED"

      api :post, "/users/#{other_id}/restore", token: admin
      expect_status 201
      expect(data).to include("isActive" => true, "deletedAt" => nil)
      api :post, "/users/#{other_id}/restore", token: admin
      expect_status 409, "USER_NOT_DELETED"

      api :put, "/roles/#{role_id}/permissions", { permissions: [] }, token: admin
      expect_status 409, "LAST_PERMISSION_HOLDER"

      api :get, "/audit?action=user.delete", token: admin
      expect(data.map { it["entityId"] }.uniq).to eq([ other_id ])
    end
  end

  describe "bulk" do
    it "applies each action per id and reports failures per id" do
      a = create_user("a@test.local")
      b = create_user("b@test.local")
      missing = SecureRandom.uuid

      api :post, "/users/bulk", { ids: [ a.id, b.id, admin_id, missing, a.id ], action: "deactivate" }, token: admin
      expect_status 200
      expect(data["succeeded"]).to eq([ a.id, b.id ])
      expect(data["failed"].map { it.values_at("id", "code") }).to eq([ [ admin_id, "CANNOT_MODIFY_SELF" ], [ missing, "USER_NOT_FOUND" ] ])
      expect([ a, b ].map { it.reload.is_active }).to eq([ false, false ])

      api :post, "/users/bulk", { ids: [ a.id ], action: "activate" }, token: admin
      expect(a.reload.is_active).to be(true)
      api :post, "/users/bulk", { ids: [ a.id, b.id ], action: "delete" }, token: admin
      expect(User.trashed.count).to eq(2)
      api :post, "/users/bulk", { ids: [ a.id, admin_id ], action: "restore" }, token: admin
      expect(data["failed"].map { it["code"] }).to eq([ "USER_NOT_DELETED" ])
      expect(AuditLog.where(action: "user.bulk").count).to eq(4)
    end

    it "validates the request" do
      api :post, "/users/bulk", { ids: [], action: "x" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :post, "/users/bulk", { ids: [ "nope" ], action: "delete" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :post, "/users/bulk", { ids: Array.new(101) { SecureRandom.uuid }, action: "delete" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
    end
  end

  describe "export" do
    it "downloads CSV and XLSX with formula injection neutralised" do
      create_user("evil@test.local", full_name: "=HYPERLINK(\"x\")")

      api :get, "/users/export?format=csv", token: admin
      expect_status 200
      expect(response.headers["Content-Disposition"]).to start_with("attachment").and include("users-")
      expect(response.media_type).to eq("text/csv")
      lines = response.body.delete_prefix("\uFEFF").split("\r\n")
      expect(lines.first).to eq("email,fullName,role,status,emailVerifiedAt,lastLoginAt,createdAt")
      expect(response.body).to include("'=HYPERLINK")

      api :get, "/users/export?format=xlsx&search=evil", token: admin
      expect(response.body).to start_with("PK")
      api :get, "/users/export?format=pdf", token: admin
      expect_status 400, "VALIDATION_ERROR"
      expect(AuditLog.where(action: "user.export").count).to eq(2)
    end
  end

  describe "import" do
    let(:csv) { "email,fullName,role\nok@test.local,Ok,role-admin@test.local\nbad,Bad,nope\nok@test.local,Again,role-admin@test.local\n" }

    it "offers a template" do
      api :get, "/users/import-template", token: admin
      expect(response.body).to include("email,fullName,role")
    end

    it "previews every problem, then imports the valid rows as invites" do
      upload "/users/import/preview", "file", "u.csv", csv, token: admin, type: "text/csv"
      expect_status 200
      expect(data.map { [ it["row"], it["errors"] ] }).to eq([
        [ 2, [] ],
        [ 3, [ "email: invalid email", "unknown role \"nope\"" ] ],
        [ 4, [ "email already exists" ] ]
      ])
      expect(User.where(email: "ok@test.local")).not_to exist

      upload "/users/import", "file", "u.csv", csv, token: admin, type: "text/csv"
      expect_status 201
      expect(data["created"]).to eq(1)
      expect(data["errors"].map { it["row"] }).to eq([ 3, 4 ])
      expect(User.find_by(email: "ok@test.local")).to be_invited
      expect(mails.size).to eq(1)
    end

    it "accepts semicolon CSVs with a BOM" do
      upload "/users/import/preview", "file", "u.csv", "\uFEFFemail;fullName;role\nx@test.local;X;role-admin@test.local\n", token: admin
      expect(data.map { it["errors"] }).to eq([ [] ])
    end

    it "reports a row whose email was taken after the preview instead of aborting" do
      import = UserImport.parse(csv)
      import.rows # previewed while the email is still free
      create_user("ok@test.local")
      expect(import.import!).to eq(created: 0, errors: [ { row: 2, message: "Email already in use" },
                                                         { row: 3, message: "email: invalid email; unknown role \"nope\"" },
                                                         { row: 4, message: "email already exists" } ])
    end

    it "rejects broken files" do
      upload "/users/import/preview", "file", "u.csv", "a,b\n1,2\n", token: admin
      expect_status 400, "INVALID_IMPORT_FILE"
      upload "/users/import/preview", "file", "u.csv", "", token: admin
      expect_status 400, "INVALID_IMPORT_FILE"
      upload "/users/import", "file", "u.csv", "email,fullName,role\n#{"x@y.z,X,Y\n" * 1001}", token: admin
      expect_status 400, "INVALID_IMPORT_FILE"
      api :post, "/users/import", token: admin
      expect_status 400, "INVALID_IMPORT_FILE"
    end
  end

  describe "roles" do
    it "creates, renames, grants and deletes roles" do
      api :post, "/roles", { name: "Editor", description: " d ", requireTwoFactor: true }, token: admin
      expect_status 201
      id = data["id"]
      expect(data).to include("description" => "d", "requireTwoFactor" => true, "userCount" => 0, "isSystem" => false)
      api :post, "/roles", { name: "Editor" }, token: admin
      expect_status 409, "ROLE_NAME_TAKEN"
      api :post, "/roles", { name: "" }, token: admin
      expect_status 400, "VALIDATION_ERROR"

      api :patch, "/roles/#{id}", { name: "Writer" }, token: admin
      expect_status 200
      api :put, "/roles/#{id}/permissions", { permissions: [ { resource: "audit", action: "view", scope: "all" },
                                                           { resource: "users", action: "manage", scope: "self" } ] }, token: admin
      expect_status 200
      expect(data["permissions"].map { it.values_at("resource", "scope") }).to eq([ %w[audit all], %w[users self] ])
      api :put, "/roles/#{id}/permissions", { permissions: [ { resource: "audit", action: "nope", scope: "all" } ] }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :put, "/roles/#{id}/permissions", { permissions: [ { resource: "audit", action: "view", scope: "galaxy" } ] }, token: admin
      expect_status 400, "VALIDATION_ERROR"

      api :get, "/roles?search=writ", token: admin
      expect(data.map { it["name"] }).to eq([ "Writer" ])
      api :get, "/roles/#{id}", token: admin
      expect_status 200

      create_user("member@test.local").update!(role_id: id)
      api :delete, "/roles/#{id}", token: admin
      expect_status 409, "ROLE_IN_USE"
      User.find_by(email: "member@test.local").update!(role_id:)
      api :delete, "/roles/#{id}", token: admin
      expect_status 200
      api :get, "/roles/#{id}", token: admin
      expect_status 404, "ROLE_NOT_FOUND"
    end

    it "keeps system roles immutable but lets them require 2FA" do
      system = Role.create!(name: "Super Admin", is_system: true)
      api :patch, "/roles/#{system.id}", { name: "X" }, token: admin
      expect_status 403, "SYSTEM_ROLE_IMMUTABLE"
      api :patch, "/roles/#{system.id}", { name: "Super Admin", requireTwoFactor: true }, token: admin
      expect_status 200
      api :delete, "/roles/#{system.id}", token: admin
      expect_status 403, "SYSTEM_ROLE_IMMUTABLE"
      api :put, "/roles/#{system.id}/permissions", { permissions: [] }, token: admin
      expect_status 403, "SYSTEM_ROLE_IMMUTABLE"
    end

    it "lets a guarded permission go once another role holds it" do
      backup = Role.create!(name: "Backup")
      backup.role_permissions.create!(resource: "users", action: "manage", scope: "all")
      backup.role_permissions.create!(resource: "roles", action: "manage", scope: "all")
      api :put, "/roles/#{role_id}/permissions", { permissions: [] }, token: admin
      expect_status 200
    end

    it "serves the permission catalog" do
      api :get, "/permissions", token: admin
      expect(data).to include("scopes" => %w[self team all])
      expect(data["permissions"].size).to eq(Policy::PERMISSIONS.size)
    end
  end
end
