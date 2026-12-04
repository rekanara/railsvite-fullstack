require "net/http"

# Firebase Cloud Messaging over the HTTP v1 API, authenticated with a
# service-account JWT grant. Disabled (nil) without FIREBASE_SERVICE_ACCOUNT_PATH.
class PushClient
  SCOPE = "https://www.googleapis.com/auth/firebase.messaging"

  def self.instance
    return @instance if defined?(@instance)
    path = Rails.configuration.app.firebase_service_account_path
    @instance = path.present? ? new(JSON.parse(File.read(path))) : nil
  rescue StandardError => e
    Rails.logger.error("firebase init failed; push disabled: #{e.message}")
    @instance = nil
  end

  def initialize(account)
    @account = account
    raise ArgumentError, "fcm: project_id missing in service account" if account["project_id"].blank?
  end

  # Sends one message per token (v1 has no multicast) and returns the tokens
  # FCM reported as unregistered, so the caller can drop them.
  # ponytail: sequential sends; add a thread pool if one announcement must
  # reach many thousands of devices quickly.
  def send_to(tokens, title:, body:, image_url: nil, data: {})
    uri = URI("https://fcm.googleapis.com/v1/projects/#{@account['project_id']}/messages:send")
    notification = { title:, body:, image: image_url.presence }.compact
    tokens.select do |token|
      res = Net::HTTP.post(uri, { message: { token:, notification:, data: } }.to_json,
                           "Content-Type" => "application/json", "Authorization" => "Bearer #{access_token}")
      next false if res.is_a?(Net::HTTPSuccess)
      unregistered?(res.body).tap { Rails.logger.error("fcm send rejected: #{res.code} #{res.body}") unless it }
    rescue StandardError => e
      Rails.logger.error("fcm send failed: #{e.message}")
      false
    end
  end

  private

  def unregistered?(body)
    error = JSON.parse(body.to_s)["error"] || {}
    error["status"] == "UNREGISTERED" || Array(error["details"]).any? { it["errorCode"] == "UNREGISTERED" }
  rescue JSON::ParserError
    false
  end

  def access_token
    return @token if @token && @token_expires_at > 1.minute.from_now
    now = Time.current.to_i
    assertion = JWT.encode({ iss: @account["client_email"], scope: SCOPE, aud: @account["token_uri"], iat: now, exp: now + 3600 },
                           OpenSSL::PKey::RSA.new(@account["private_key"]), "RS256")
    res = Net::HTTP.post_form(URI(@account["token_uri"]), grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion:)
    data = JSON.parse(res.body)
    @token_expires_at = Time.current + data.fetch("expires_in").to_i
    @token = data.fetch("access_token")
  end
end
