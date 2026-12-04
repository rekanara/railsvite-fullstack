module Api
  module V1
    # Payment provider callbacks (public, verified by signature).
    class WebhooksController < ApplicationController
      SIGNATURE = /\A\h{128}\z/

      allow_unauthenticated_access
      # Providers retry in bursts, so the callback has its own bucket.
      throttle :webhook, to: Rails.configuration.app.webhook_throttle_limit

      def midtrans
        render_ok duplicate: WebhookEvent.receive_midtrans(midtrans_payload)
      end

      private

      # Validates the untrusted body: string values only, bounded fields.
      def midtrans_payload
        body = request.request_parameters
        raise ApiError::Validation, "body: invalid JSON" unless body.is_a?(Hash)
        body.each { |key, value| raise ApiError::Validation, "#{key}: expected string" unless value.is_a?(String) }

        problems = { "order_id" => [ 100, true ], "status_code" => [ 10, true ], "gross_amount" => [ 30, true ],
                     "transaction_status" => [ 50, false ], "transaction_id" => [ 100, false ] }
          .filter_map { |field, (max, required)| "#{field}: invalid" if (required && body[field].blank?) || body[field].to_s.size > max }
        problems << "signature_key: invalid" unless body["signature_key"].to_s.match?(SIGNATURE)
        raise ApiError::Validation, problems.join("; ") if problems.any?
        body.to_h
      end
    end
  end
end
