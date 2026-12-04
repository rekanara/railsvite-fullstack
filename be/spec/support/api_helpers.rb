# Small helpers instead of factories: users with a role and grants, JSON
# requests, uploads, and envelope accessors (mirrors the Go e2e helpers).
module ApiHelpers
  PASSWORD = "Password123!"
  ALL = Policy::PERMISSIONS
  PNG = "\x89PNG\r\n\x1a\n\0\0".b

  # A role "role-<email>" holding `perms` at `scope`, plus an active user in it.
  # Returns [user_id, role_id] like the Go helper.
  def seed_user(email, perms = [], scope: "all", **attrs)
    user = create_user(email, perms, scope:, **attrs)
    [ user.id, user.role_id ]
  end

  def create_user(email, perms = [], scope: "all", **attrs)
    role = Role.create!(name: "role-#{email}")
    perms.each { role.role_permissions.create!(it.merge(scope:)) }
    User.create!(email:, full_name: "Test", role:, password: PASSWORD, **attrs)
  end

  def admin_token(email = "admin@test.local")
    seed_user(email, ALL)
    login(email).first
  end

  def api(method, path, body = nil, token: nil, headers: {})
    headers = headers.merge("Authorization" => "Bearer #{token}") if token
    if body
      headers = headers.merge("CONTENT_TYPE" => "application/json")
      body = body.is_a?(String) ? body : body.to_json
    end
    process method, "/api/v1#{path}", params: body, headers: headers
    response
  end

  def upload(path, field, filename, content, token:, type: "application/octet-stream")
    file = Rack::Test::UploadedFile.new(StringIO.new(content), type, original_filename: filename)
    post "/api/v1#{path}", params: { field => file }, headers: { "Authorization" => "Bearer #{token}" }
    response
  end

  def login(email, password = PASSWORD)
    api :post, "/auth/login", { email:, password: }
    expect(response).to have_http_status(201), response.body
    [ data["accessToken"], refresh_cookie ]
  end

  def refresh_cookie = response.headers["Set-Cookie"].to_s[/refresh_token=([^;]*)/, 1].presence

  # Sends only the given refresh token (the test cookie jar would add the last one).
  def refresh_with(token)
    cookies.delete("refresh_token")
    api :post, "/auth/refresh", nil, headers: (token ? { "Cookie" => "refresh_token=#{token}" } : {})
  end

  def body = JSON.parse(response.body)
  def data = body["data"]

  def expect_status(code, error = nil)
    expect(response.status).to eq(code), response.body
    expect(body.dig("error", "code")).to eq(error) if error
  end

  def mails = ActionMailer::Base.deliveries
  def last_mail_text = mails.last.text_part.decoded
  def token_from_mail = last_mail_text[/\?token=(\S+)/, 1]

  # Fills the rate-limit counter so the next request in `bucket` is over the limit.
  def exhaust_throttle(bucket, limit)
    Rails.cache.write("rate-limit:#{bucket}:127.0.0.1", limit)
  end
end
