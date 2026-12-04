# Small request helpers mirroring the Go e2e suite (seed_user, login, expect).
module ApiHelpers
  PASSWORD = "Password123!"
  ALL = Policy::PERMISSIONS

  # A role named "role-<email>" holding `perms` at scope all, plus an active user in it.
  def seed_user(email, perms = [])
    role = Role.create!(name: "role-#{email}")
    perms.each { role.role_permissions.create!(it.merge(scope: "all")) }
    user = User.create!(email:, full_name: "Test", role:, password: PASSWORD)
    [ user.id, role.id ]
  end

  def api(method, path, body = nil, token: nil, headers: {})
    headers = headers.merge("Authorization" => "Bearer #{token}") if token
    if body
      headers["CONTENT_TYPE"] = "application/json"
      body = body.to_json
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

  def refresh_cookie = response.headers["Set-Cookie"].to_s[/refresh_token=([^;]*)/, 1]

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

  def last_mail_text = ActionMailer::Base.deliveries.last.text_part.decoded
  def token_from_mail = last_mail_text[/\?token=(\S+)/, 1]
end
