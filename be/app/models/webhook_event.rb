# Provider callbacks, stored once per (provider, event_key) and processed
# idempotently: duplicates answer duplicate=true, failures stay "failed" for
# inspection and replay.
class WebhookEvent < ApplicationRecord
  ProviderDisabled = ApiError.define(:service_unavailable, "WEBHOOK_PROVIDER_DISABLED", "Midtrans is not configured")
  BadSignature = ApiError.define(:unauthorized, "INVALID_WEBHOOK_SIGNATURE", "Invalid webhook signature")
  NotFound = ApiError.define(:not_found, "WEBHOOK_EVENT_NOT_FOUND", "Webhook event not found")
  Unsupported = ApiError.define(:bad_request, "WEBHOOK_PROVIDER_UNSUPPORTED", "Webhook provider is not supported")
  NotFailed = ApiError.define(:bad_request, "WEBHOOK_REPLAY_NOT_FAILED", "Only failed webhook events can be replayed")

  STATUSES = %w[received processed failed].freeze

  class << self
    # Applies a verified Midtrans notification to your payment domain.
    # ponytail: nothing to apply yet (no orders). Mark an order paid on
    # settlement here.
    attr_accessor :midtrans_handler

    # sha512(order_id + status_code + gross_amount + server key).
    def midtrans_signature_valid?(payload, server_key)
      return false if server_key.blank? || payload["signature_key"].blank?
      expected = OpenSSL::Digest::SHA512.hexdigest("#{payload['order_id']}#{payload['status_code']}#{payload['gross_amount']}#{server_key}")
      Secrets.secure_compare(expected, payload["signature_key"].downcase)
    end

    def midtrans_key(payload) = payload.values_at("order_id", "transaction_id", "transaction_status", "status_code", "gross_amount").join(":")

    # Verifies, stores once, then processes. Returns true for a duplicate.
    def receive_midtrans(payload)
      server_key = Rails.configuration.app.midtrans_server_key
      raise ProviderDisabled if server_key.blank?
      raise BadSignature unless midtrans_signature_valid?(payload, server_key)

      key = midtrans_key(payload)
      insert_all([ { id: SecureRandom.uuid_v7, provider: "midtrans", event_key: key,
                     event_type: payload["transaction_status"].presence || "unknown", payload: } ],
                 unique_by: %i[provider event_key])
      find_by!(provider: "midtrans", event_key: key).process { midtrans_handler&.call(payload) }
    end
  end

  # Claims a fresh/failed (or stuck) event, runs the block, records the outcome.
  # Returns true when someone else holds or already handled it.
  def process
    claimed = self.class.where(id:)
      .where("status IN ('received', 'failed') OR (status = 'processing' AND received_at < ?)", 5.minutes.ago)
      .update_all(status: "processing", error: nil)
    return true if claimed.zero?

    yield
    update_columns(status: "processed", processed_at: Time.current)
    false
  rescue StandardError => e
    # Keep it "failed" for inspection/replay; the 500 makes Midtrans retry.
    Rails.logger.error("midtrans webhook failed: #{event_key}: #{e.message}")
    update_columns(status: "failed", error: e.message.first(1000))
    raise
  end

  def replay!
    raise Unsupported unless provider == "midtrans"
    raise NotFailed unless status == "failed"
    self.class.receive_midtrans(payload)
  end

  def as_json(*)
    { id:, provider:, eventKey: event_key, eventType: event_type, status:, error:, payload:, receivedAt: received_at, processedAt: processed_at }
  end
end
