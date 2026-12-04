# Per-IP rate limits on Rails' built-in `rate_limit`, counted in Rails.cache
# (Redis when configured, so limits hold across instances).
module Throttling
  extend ActiveSupport::Concern

  class_methods do
    # `bucket` names a counter shared by every controller that uses it.
    def throttle(bucket, to:, **options)
      rate_limit to:, within: 1.minute, by: :client_ip, store: Rails.cache, scope: bucket.to_s,
        with: -> { raise ApiError::TooManyRequests }, **options
    end
  end

  included do
    throttle :global, to: Rails.configuration.app.throttle_limit
  end
end
