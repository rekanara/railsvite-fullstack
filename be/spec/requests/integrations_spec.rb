require "rails_helper"

RSpec.describe "Webhooks and API keys", type: :request do
  let(:admin) { admin_token }

  describe "Midtrans" do
    let(:payload) do
      p = { order_id: "o1", status_code: "200", gross_amount: "10000.00", transaction_status: "settlement", transaction_id: "t1" }
      p.merge(signature_key: Digest::SHA512.hexdigest("o1" "200" "10000.00" "test-server-key"))
    end

    after { WebhookEvent.midtrans_handler = nil }

    it "verifies the signature and processes each event once" do
      calls = 0
      WebhookEvent.midtrans_handler = ->(_) { calls += 1 }
      api :post, "/webhooks/midtrans", payload
      expect_status 200
      expect(data["duplicate"]).to be(false)
      api :post, "/webhooks/midtrans", payload.merge(signature_key: payload[:signature_key].upcase)
      expect(data["duplicate"]).to be(true)
      expect(calls).to eq(1)

      api :post, "/webhooks/midtrans", payload.merge(signature_key: "a" * 128)
      expect_status 401, "INVALID_WEBHOOK_SIGNATURE"
      api :post, "/webhooks/midtrans", payload.merge(gross_amount: "1.00") # signed for another amount
      expect_status 401, "INVALID_WEBHOOK_SIGNATURE"
      api :post, "/webhooks/midtrans", { order_id: 1 }
      expect_status 400, "VALIDATION_ERROR"
      api :post, "/webhooks/midtrans", "[1]"
      expect_status 400, "VALIDATION_ERROR"

      api :get, "/webhooks/events?status=processed&provider=midtrans", token: admin
      expect(data.map { it.values_at("eventType", "status") }).to eq([ %w[settlement processed] ])
    end

    it "keeps a failed event for replay" do
      WebhookEvent.midtrans_handler = ->(_) { raise "order service down" }
      ENV["RAISE_ERRORS"] = nil
      api :post, "/webhooks/midtrans", payload
      expect_status 500, "INTERNAL_SERVER_ERROR" # makes Midtrans retry
      event = WebhookEvent.sole
      expect(event).to have_attributes(status: "failed", error: "order service down")

      api :post, "/webhooks/events/#{event.id}/replay", token: admin
      expect_status 500
      WebhookEvent.midtrans_handler = nil
      api :post, "/webhooks/events/#{event.id}/replay", token: admin
      expect_status 200
      expect(event.reload.status).to eq("processed")
      api :post, "/webhooks/events/#{event.id}/replay", token: admin
      expect_status 400, "WEBHOOK_REPLAY_NOT_FAILED"
      api :post, "/webhooks/events/#{SecureRandom.uuid}/replay", token: admin
      expect_status 404, "WEBHOOK_EVENT_NOT_FOUND"
    ensure
      ENV["RAISE_ERRORS"] = "1"
    end

    it "answers 503 while Midtrans is not configured" do
      allow(Rails.configuration).to receive(:app).and_return(Rails.configuration.app.with(midtrans_server_key: nil))
      api :post, "/webhooks/midtrans", payload
      expect_status 503, "WEBHOOK_PROVIDER_DISABLED"
    end
  end

  describe "API keys" do
    it "shows the plaintext once and stores only a digest" do
      api :post, "/api-keys", { name: "CI" }, token: admin
      expect_status 201
      id, plain = data.values_at("id", "key")
      expect(plain).to start_with("rk_")
      expect(plain.size).to be >= 40
      expect(ApiKey.find(id).key_digest).to eq(Digest::SHA256.hexdigest(plain))
      expect(ApiKey.authenticate(plain)&.id).to eq(id)

      api :get, "/api-keys", token: admin
      expect(response.body).not_to include(plain)
      expect(data.first).to include("prefix" => plain.first(10), "isActive" => true)

      api :patch, "/api-keys/#{id}", { isActive: false }, token: admin
      expect_status 200
      expect(ApiKey.authenticate(plain)).to be_nil
      api :post, "/api-keys", { name: "" }, token: admin
      expect_status 400, "VALIDATION_ERROR"
      api :delete, "/api-keys/#{id}", token: admin
      expect_status 204
      api :delete, "/api-keys/#{id}", token: admin
      expect_status 404, "API_KEY_NOT_FOUND"
    end
  end
end
