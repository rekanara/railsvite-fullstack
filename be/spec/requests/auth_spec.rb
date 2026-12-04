require "rails_helper"

RSpec.describe "Auth", type: :request do
  it "wraps answers in the envelope" do
    api :get, "/health"
    expect_status 200
    expect(body["status"]).to include("type" => "SUCCESS", "messageInd" => "OK")
    expect(body.dig("status", "timeStamp")).to end_with("+07:00")
    expect(response.headers["X-Request-Id"]).to be_present
  end

  describe "login" do
    before { seed_user("u@test.local") }

    it "rejects bad credentials alike for unknown and known emails" do
      api :post, "/auth/login", { email: "u@test.local", password: "wrong-password" }
      expect_status 401, "INVALID_CREDENTIALS"
      api :post, "/auth/login", { email: "ghost@test.local", password: ApiHelpers::PASSWORD }
      expect_status 401, "INVALID_CREDENTIALS"
      api :post, "/auth/login", { email: "bad" }
      expect_status 400, "VALIDATION_ERROR"
    end

    it "refuses deactivated, deleted and invited users" do
      User.find_by(email: "u@test.local").update!(is_active: false)
      api :post, "/auth/login", { email: "u@test.local", password: ApiHelpers::PASSWORD }
      expect_status 401, "INVALID_CREDENTIALS"
      User.create!(email: "inv@test.local", role: Role.first)
      api :post, "/auth/login", { email: "inv@test.local", password: ApiHelpers::PASSWORD }
      expect_status 401, "INVALID_CREDENTIALS"
    end

    it "sets an HttpOnly, Secure, SameSite=Strict refresh cookie scoped to /api/v1/auth" do
      login("u@test.local")
      cookie = response.headers["Set-Cookie"].to_s.downcase
      expect(cookie).to include("path=/api/v1/auth", "httponly", "secure", "samesite=strict")
      expect(data).to include("requiresTwoFactor" => false, "accessTokenExpiresInSeconds" => 900)
    end

    it "is throttled per IP in its own bucket" do
      exhaust_throttle(:login, Rails.configuration.app.login_throttle_limit)
      api :post, "/auth/login", { email: "u@test.local", password: ApiHelpers::PASSWORD }
      expect_status 429, "TOO_MANY_REQUESTS"
      api :get, "/health"
      expect_status 200
    end

    it "has a global per-IP limit for everything else" do
      exhaust_throttle(:global, Rails.configuration.app.throttle_limit)
      api :get, "/health"
      expect_status 429, "TOO_MANY_REQUESTS"
    end
  end

  describe "refresh" do
    before { seed_user("u@test.local") }

    it "rotates the token and revokes the whole session on reuse" do
      _, first = login("u@test.local")

      refresh_with(first)
      expect_status 200
      expect(data["accessToken"]).to be_present
      second = refresh_cookie
      expect(second).to be_present
      expect(second).not_to eq(first)

      refresh_with(first)
      expect_status 401, "REFRESH_TOKEN_REUSE_DETECTED"
      expect(response.headers["Set-Cookie"]).to include("refresh_token=;")
      refresh_with(second)
      expect_status 401, "INVALID_REFRESH_TOKEN"
      expect(Session.sole.revoked_at).to be_present
    end

    it "needs a token" do
      refresh_with(nil)
      expect_status 401, "MISSING_REFRESH_TOKEN"
      refresh_with("nope")
      expect_status 401, "INVALID_REFRESH_TOKEN"
    end

    it "signs out a user deactivated since login" do
      _, refresh = login("u@test.local")
      User.find_by(email: "u@test.local").update_column(:is_active, false)
      refresh_with(refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"
      expect(Session.sole.revoked_at).to be_present
    end

    it "gives mobile clients the refresh token in the body, without a cookie" do
      api :post, "/auth/login", { email: "u@test.local", password: ApiHelpers::PASSWORD }, headers: { "X-Client" => "mobile" }
      expect_status 201
      expect(data["refreshToken"]).to be_present
      expect(response.headers["Set-Cookie"]).to be_blank

      api :post, "/auth/refresh", { refreshToken: data["refreshToken"] }, headers: { "X-Client" => "mobile" }
      expect_status 200
      expect(data["refreshToken"]).to be_present
      api :post, "/auth/refresh", nil, headers: { "X-Client" => "mobile" }
      expect_status 401, "MISSING_REFRESH_TOKEN"
    end
  end

  describe "logout" do
    it "revokes the session and is idempotent" do
      seed_user("u@test.local")
      _, refresh = login("u@test.local")
      cookies.delete("refresh_token")
      api :post, "/auth/logout", nil, headers: { "Cookie" => "refresh_token=#{refresh}" }
      expect_status 204
      refresh_with(refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"
      api :post, "/auth/logout"
      expect_status 204
    end
  end

  describe "me" do
    it "returns the profile with the role's grants" do
      seed_user("u@test.local", [ { resource: "audit", action: "view" } ])
      token, = login("u@test.local")
      api :get, "/auth/me", token: token
      expect_status 200
      expect(data).to include("email" => "u@test.local", "emailVerified" => false)
      expect(data["permissions"]).to eq([ { "resource" => "audit", "action" => "view", "scope" => "all" } ])
    end

    it "rejects missing, forged and expired tokens" do
      api :get, "/auth/me"
      expect_status 401, "UNAUTHORIZED"
      api :get, "/auth/me", token: JWT.encode({ sub: "x", exp: 1.hour.from_now.to_i }, "x" * 32, "HS256")
      expect_status 401
      user = create_user("u@test.local")
      expired = travel_to(1.hour.ago) { AccessToken.issue(user, SecureRandom.uuid) }
      api :get, "/auth/me", token: expired
      expect_status 401
    end

    it "locks out a user deactivated mid-session, also from self-service" do
      seed_user("u@test.local")
      token, = login("u@test.local")
      User.find_by(email: "u@test.local").update_column(:is_active, false)
      api :get, "/auth/me", token: token
      expect_status 401, "SESSION_USER_NOT_FOUND"
      api :get, "/account/two-factor", token: token
      expect_status 401, "SESSION_USER_NOT_FOUND"
    end
  end

  describe "role-required 2FA" do
    let!(:role_id) { seed_user("totp@test.local", [ { resource: "users", action: "manage" } ]).last }

    before { Role.find(role_id).update!(require_two_factor: true) }

    def challenge
      api :post, "/auth/login", { email: "totp@test.local", password: ApiHelpers::PASSWORD }
      expect_status 201
      data
    end

    def enroll
      first = challenge
      api :post, "/auth/2fa/verify", { challengeToken: first["challengeToken"], code: ROTP::TOTP.new(first["manualKey"]).now }
      expect_status 201
      [ first["manualKey"], data ]
    end

    it "enrolls on first login, then challenges, with single-use backup codes" do
      first = challenge
      expect(first).to include("requiresTwoFactor" => true, "setupRequired" => true)
      expect(first["otpauthUrl"]).to start_with("otpauth://totp/")
      expect(response.headers["Set-Cookie"]).to be_blank

      _, verified = enroll
      codes = verified["backupCodes"]
      expect(codes.size).to eq(10)
      expect(verified["accessToken"]).to be_present

      second = challenge
      expect(second["setupRequired"]).to be(false)
      expect(second).not_to have_key("manualKey")
      api :post, "/auth/2fa/verify-backup", { challengeToken: second["challengeToken"], backupCode: codes[0] }
      expect_status 201
      token = data["accessToken"]

      api :post, "/auth/2fa/verify-backup", { challengeToken: challenge["challengeToken"], backupCode: codes[0] }
      expect_status 401, "INVALID_TWO_FACTOR_CODE"

      api :get, "/account/two-factor", token: token
      expect(data).to include("enabled" => true, "required" => true, "backupCodesRemaining" => 9)
      api :post, "/account/two-factor/disable", { currentPassword: ApiHelpers::PASSWORD }, token: token
      expect_status 403, "TWO_FACTOR_REQUIRED"
    end

    it "accepts a TOTP code only once" do
      secret, = enroll
      used = ROTP::TOTP.new(secret).now
      api :post, "/auth/2fa/verify", { challengeToken: challenge["challengeToken"], code: used }
      expect_status 401, "INVALID_TWO_FACTOR_CODE"
      api :post, "/auth/2fa/verify", { challengeToken: challenge["challengeToken"], code: ROTP::TOTP.new(secret).at(30.seconds.from_now) }
      expect_status 201
    end

    it "burns a challenge after too many wrong codes" do
      secret, = enroll
      token = challenge["challengeToken"]
      Policy::MAX_CODE_ATTEMPTS.times do
        api :post, "/auth/2fa/verify", { challengeToken: token, code: "000000" }
        expect_status 401, "INVALID_TWO_FACTOR_CODE"
      end
      api :post, "/auth/2fa/verify", { challengeToken: token, code: ROTP::TOTP.new(secret).at(30.seconds.from_now) }
      expect_status 401, "INVALID_TWO_FACTOR_CODE"
    end

    it "rejects unknown or expired challenges" do
      api :post, "/auth/2fa/verify", { challengeToken: "x" * 40, code: "123456" }
      expect_status 401, "INVALID_TWO_FACTOR_CODE"
      token = challenge["challengeToken"]
      travel Policy::TWO_FACTOR_CHALLENGE_TTL + 1.second do
        api :post, "/auth/2fa/verify-backup", { challengeToken: token, backupCode: "12345-12345" }
        expect_status 401, "INVALID_TWO_FACTOR_CODE"
      end
    end
  end

  describe "invites" do
    it "creates an invited user who sets a password once" do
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
      expect(User.find_by(email: "new@test.local")).to have_attributes(full_name: "Neo", email_verified_at: be_present)
      login("new@test.local")
    end

    it "re-sends only to users who have not accepted, invalidating the old link" do
      _, role_id = seed_user("admin@test.local", ApiHelpers::ALL)
      admin, = login("admin@test.local")
      api :post, "/users", { email: "new@test.local", fullName: "New", roleId: role_id }, token: admin
      id = data["id"]
      old = token_from_mail

      api :post, "/users/#{id}/invite", token: admin
      expect_status 204
      api :post, "/auth/accept-invite", { token: old, fullName: "N", password: ApiHelpers::PASSWORD }
      expect_status 400, "INVALID_TOKEN"
      api :post, "/auth/accept-invite", { token: token_from_mail, fullName: "N", password: ApiHelpers::PASSWORD }
      expect_status 204

      api :post, "/users/#{id}/invite", token: admin
      expect_status 409, "USER_ALREADY_ACTIVE"
    end
  end

  describe "password reset" do
    before { seed_user("u@test.local") }

    it "resets by web link, once, and signs out every session" do
      _, refresh = login("u@test.local")
      api :post, "/auth/forgot-password", { email: "U@test.local" }
      expect_status 204
      token = token_from_mail
      expect(last_mail_text).to include("http://web.test/reset-password?token=")

      api :post, "/auth/reset-password", { channel: "web", token:, newPassword: "NewPassword123!" }
      expect_status 204
      login("u@test.local", "NewPassword123!")
      refresh_with(refresh)
      expect_status 401, "INVALID_REFRESH_TOKEN"

      api :post, "/auth/reset-password", { channel: "web", token:, newPassword: "Another123!" }
      expect_status 204
      login("u@test.local", "NewPassword123!")
    end

    it "resets by mobile OTP, capped at MAX_CODE_ATTEMPTS misses" do
      api :post, "/auth/forgot-password", { email: "u@test.local", channel: "mobile" }
      otp = last_mail_text[/\b(\d{6})\b/, 1]
      wrong = otp == "000000" ? "111111" : "000000"
      Policy::MAX_CODE_ATTEMPTS.times do
        api :post, "/auth/reset-password", { channel: "mobile", email: "u@test.local", otp: wrong, newPassword: "NewPassword123!" }
        expect_status 204
      end
      api :post, "/auth/reset-password", { channel: "mobile", email: "u@test.local", otp:, newPassword: "NewPassword123!" }
      login("u@test.local") # old password still works: the code was burnt

      api :post, "/auth/forgot-password", { email: "u@test.local", channel: "mobile" }
      api :post, "/auth/reset-password", { channel: "mobile", email: "u@test.local", otp: last_mail_text[/\b(\d{6})\b/, 1], newPassword: "NewPassword123!" }
      login("u@test.local", "NewPassword123!")
    end

    it "never reveals whether an account exists" do
      api :post, "/auth/forgot-password", { email: "ghost@test.local" }
      expect_status 204
      expect(mails).to be_empty
      api :post, "/auth/reset-password", { channel: "web", token: "x" * 40, newPassword: "NewPassword123!" }
      expect_status 204
      api :post, "/auth/reset-password", { channel: "mobile", newPassword: "NewPassword123!" }
      expect_status 400, "VALIDATION_ERROR"
    end
  end

  describe "email verification" do
    it "mails a link that verifies once" do
      seed_user("u@test.local")
      token, = login("u@test.local")
      api :post, "/account/verify-email", token: token
      expect_status 204
      link = token_from_mail

      api :post, "/auth/verify-email", { token: link }
      expect_status 204
      api :post, "/auth/verify-email", { token: link }
      expect_status 400, "INVALID_TOKEN"
      api :get, "/auth/me", token: token
      expect(data["emailVerified"]).to be(true)

      expect { api :post, "/account/verify-email", token: token }.not_to change { mails.size }
    end
  end
end
