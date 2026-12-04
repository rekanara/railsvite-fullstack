require "rails_helper"

RSpec.describe "Auth", type: :request do
  it "wraps answers in the envelope" do
    api :get, "/health"
    expect_status 200
    expect(body["status"]).to include("type" => "SUCCESS", "messageInd" => "OK")
    expect(body.dig("status", "timeStamp")).to end_with("+07:00")
    expect(response.headers["X-Request-Id"]).to be_present
  end

  it "answers unknown routes with 401, then the 404 envelope once signed in" do
    api :get, "/nope"
    expect_status 401, "UNAUTHORIZED"
    seed_user("u@test.local")
    token, = login("u@test.local")
    api :get, "/nope", token: token
    expect_status 404
  end

  it "rotates the refresh token and revokes the family on reuse" do
    seed_user("u@test.local")
    _, first = login("u@test.local")
    cookie = response.headers["Set-Cookie"].to_s
    expect(cookie).to include("path=/api/v1/auth").and include("httponly").and include("samesite=strict")

    refresh_with(first)
    expect_status 200
    expect(data["accessToken"]).to be_present
    second = refresh_cookie

    refresh_with(first)
    expect_status 401, "REFRESH_TOKEN_REUSE_DETECTED"
    refresh_with(second)
    expect_status 401, "INVALID_REFRESH_TOKEN"
    refresh_with(nil)
    expect_status 401, "MISSING_REFRESH_TOKEN"
  end

  it "gives mobile clients the refresh token in the body, without a cookie" do
    seed_user("u@test.local")
    api :post, "/auth/login", { email: "u@test.local", password: ApiHelpers::PASSWORD }, headers: { "X-Client" => "mobile" }
    expect_status 201
    expect(data["refreshToken"]).to be_present
    expect(response.headers["Set-Cookie"]).to be_blank

    api :post, "/auth/refresh", { refreshToken: data["refreshToken"] }, headers: { "X-Client" => "mobile" }
    expect_status 200
    expect(data["refreshToken"]).to be_present
  end

  it "rejects bad credentials alike for unknown and known emails" do
    seed_user("u@test.local")
    api :post, "/auth/login", { email: "u@test.local", password: "wrong-password" }
    expect_status 401, "INVALID_CREDENTIALS"
    api :post, "/auth/login", { email: "ghost@test.local", password: ApiHelpers::PASSWORD }
    expect_status 401, "INVALID_CREDENTIALS"
    api :post, "/auth/login", { email: "bad" }
    expect_status 400, "VALIDATION_ERROR"
  end

  it "enforces role-required 2FA with single-use backup codes" do
    _, role_id = seed_user("totp@test.local", [ { resource: "users", action: "manage" } ])
    Role.find(role_id).update!(require_two_factor: true)

    api :post, "/auth/login", { email: "totp@test.local", password: ApiHelpers::PASSWORD }
    expect_status 201
    expect(data).to include("requiresTwoFactor" => true, "setupRequired" => true)
    expect(response.headers["Set-Cookie"]).to be_blank

    api :post, "/auth/2fa/verify", { challengeToken: data["challengeToken"], code: ROTP::TOTP.new(data["manualKey"]).now }
    expect_status 201
    codes = data["backupCodes"]
    expect(codes.size).to eq(10)
    expect(data["accessToken"]).to be_present

    api :post, "/auth/login", { email: "totp@test.local", password: ApiHelpers::PASSWORD }
    expect(data["setupRequired"]).to be(false)
    expect(data["manualKey"]).to be_nil
    api :post, "/auth/2fa/verify-backup", { challengeToken: data["challengeToken"], backupCode: codes[0] }
    expect_status 201
    token = data["accessToken"]

    api :post, "/auth/login", { email: "totp@test.local", password: ApiHelpers::PASSWORD }
    api :post, "/auth/2fa/verify-backup", { challengeToken: data["challengeToken"], backupCode: codes[0] }
    expect_status 401, "INVALID_TWO_FACTOR_CODE"

    api :get, "/account/two-factor", token: token
    expect_status 200
    expect(data).to include("required" => true, "backupCodesRemaining" => 9)
    api :post, "/account/two-factor/disable", { currentPassword: ApiHelpers::PASSWORD }, token: token
    expect_status 403, "TWO_FACTOR_REQUIRED"
  end

  it "accepts an invite and resets passwords by link and by OTP" do
    _, role_id = seed_user("admin@test.local", ApiHelpers::ALL)
    admin, = login("admin@test.local")

    api :post, "/users", { email: "New@Test.local", fullName: "New", roleId: role_id }, token: admin
    expect_status 201
    expect(data).to include("invited" => true, "email" => "new@test.local")
    invite = token_from_mail
    api :post, "/users", { email: "new@test.local", fullName: "Dup", roleId: role_id }, token: admin
    expect_status 409, "EMAIL_TAKEN"

    api :post, "/auth/accept-invite", { token: invite, fullName: "Neo", password: ApiHelpers::PASSWORD }
    expect_status 204
    api :post, "/auth/accept-invite", { token: invite, fullName: "Neo", password: ApiHelpers::PASSWORD }
    expect_status 400, "INVALID_TOKEN"
    login("new@test.local")

    api :post, "/auth/forgot-password", { email: "new@test.local" }
    expect_status 204
    api :post, "/auth/reset-password", { channel: "web", token: token_from_mail, newPassword: "NewPassword123!" }
    expect_status 204
    login("new@test.local", "NewPassword123!")

    api :post, "/auth/forgot-password", { email: "new@test.local", channel: "mobile" }
    otp = last_mail_text[/\b(\d{6})\b/, 1]
    api :post, "/auth/reset-password", { channel: "mobile", email: "new@test.local", otp:, newPassword: ApiHelpers::PASSWORD }
    expect_status 204
    login("new@test.local")
  end

  it "lists and revokes sessions" do
    seed_user("u@test.local")
    login("u@test.local")
    token, = login("u@test.local")
    api :get, "/account/sessions", token: token
    expect_status 200
    expect(data.size).to eq(2)
    other = data.find { !it["current"] }
    api :delete, "/account/sessions/#{other['id']}", token: token
    expect_status 204
    api :get, "/account/sessions", token: token
    expect(data.size).to eq(1)
  end
end
