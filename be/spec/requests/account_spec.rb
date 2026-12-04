require "rails_helper"

RSpec.describe "Account self-service", type: :request do
  let!(:user) { create_user("u@test.local") }
  let(:token) { login("u@test.local").first }

  it "changes the password, checking the current one, and signs out everywhere" do
    _, refresh = login("u@test.local")
    api :post, "/account/password", { currentPassword: "nope", newPassword: "NewPassword123!" }, token: token
    expect_status 401, "INVALID_CREDENTIALS"
    api :post, "/account/password", { currentPassword: ApiHelpers::PASSWORD, newPassword: "short" }, token: token
    expect_status 400, "VALIDATION_ERROR"
    api :post, "/account/password", { currentPassword: ApiHelpers::PASSWORD, newPassword: "NewPassword123!" }, token: token
    expect_status 204
    refresh_with(refresh)
    expect_status 401, "INVALID_REFRESH_TOKEN"
    login("u@test.local", "NewPassword123!")
    expect(AuditLog.where(action: "account.password.change", actor_id: user.id)).to exist
  end

  it "throttles password checks with the login bucket" do
    token
    exhaust_throttle(:login, Rails.configuration.app.login_throttle_limit)
    api :post, "/account/password", { currentPassword: "nope", newPassword: "NewPassword123!" }, token: token
    expect_status 429, "TOO_MANY_REQUESTS"
  end

  it "enrolls 2FA by choice, regenerates backup codes, resets and disables it" do
    api :post, "/account/two-factor/enable", { code: "123456" }, token: token
    expect_status 401, "INVALID_TWO_FACTOR_CODE"

    api :post, "/account/two-factor/setup", token: token
    expect_status 200
    secret = data["manualKey"]
    api :post, "/account/two-factor/enable", { code: ROTP::TOTP.new(secret).now }, token: token
    expect_status 200
    expect(data["backupCodes"].size).to eq(10)
    api :post, "/account/two-factor/setup", token: token
    expect_status 409, "TWO_FACTOR_ALREADY_ENABLED"

    api :post, "/account/two-factor/backup-codes", { currentPassword: "nope" }, token: token
    expect_status 401, "INVALID_CREDENTIALS"
    api :post, "/account/two-factor/backup-codes", { currentPassword: ApiHelpers::PASSWORD }, token: token
    expect_status 200
    expect(data["backupCodes"].size).to eq(10)

    # Enabled 2FA now challenges at login even though the role doesn't require it.
    api :post, "/auth/login", { email: "u@test.local", password: ApiHelpers::PASSWORD }
    expect(data).to include("requiresTwoFactor" => true, "setupRequired" => false)

    api :post, "/account/two-factor/reset", { currentPassword: ApiHelpers::PASSWORD }, token: token
    expect_status 204
    api :get, "/account/two-factor", token: token
    expect(data).to include("enabled" => false, "backupCodesRemaining" => 0)
    api :post, "/account/two-factor/backup-codes", { currentPassword: ApiHelpers::PASSWORD }, token: token
    expect_status 409, "TWO_FACTOR_NOT_ENABLED"
    api :post, "/account/two-factor/disable", { currentPassword: ApiHelpers::PASSWORD }, token: token
    expect_status 204
  end

  it "lists sessions and revokes one or all the others" do
    login("u@test.local")
    current = token
    api :get, "/account/sessions", token: current
    expect_status 200
    expect(data.size).to eq(2)
    expect(data.count { it["current"] }).to eq(1)
    other = data.find { !it["current"] }

    api :delete, "/account/sessions/#{other['id']}", token: current
    expect_status 204
    api :delete, "/account/sessions/#{other['id']}", token: current
    expect_status 404, "SESSION_NOT_FOUND"

    login("u@test.local")
    api :delete, "/account/sessions", token: current
    expect_status 204
    api :get, "/account/sessions", token: current
    expect(data.map { it["current"] }).to eq([ true ])
  end

  it "cannot revoke someone else's session" do
    create_user("other@test.local")
    login("other@test.local")
    api :delete, "/account/sessions/#{Session.find_by(user: User.find_by(email: 'other@test.local')).id}", token: token
    expect_status 404, "SESSION_NOT_FOUND"
  end

  it "updates the profile and push preference" do
    api :patch, "/account/profile", { fullName: "  Neo  " }, token: token
    expect_status 200
    expect(data).to eq("id" => user.id, "fullName" => "Neo")
    api :patch, "/account/profile", { fullName: "" }, token: token
    expect_status 400, "VALIDATION_ERROR"

    api :get, "/account/notifications/preferences", token: token
    expect(data).to eq("pushEnabled" => true)
    api :patch, "/account/notifications/preferences", { pushEnabled: false }, token: token
    expect(data).to eq("pushEnabled" => false)
    api :patch, "/account/notifications/preferences", {}, token: token
    expect_status 400, "VALIDATION_ERROR"
    expect(user.reload.notification_push_enabled).to be(false)
  end
end
