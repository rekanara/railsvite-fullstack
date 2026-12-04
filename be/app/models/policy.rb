# Single source of truth for the permission catalog and security limits.
# `bin/rails policy:gen` mirrors it into fe/packages/contracts; `bin/rails db:seed`
# syncs the permission table and the Super Admin role.
module Policy
  SCOPES = %w[self team all].freeze
  ACTIONS = %w[manage view create edit delete].freeze
  RESOURCES = %w[users roles permissions audit settings announcements webhooks apiKeys].freeze

  # Add a pair here (then policy:gen and db:seed) before using it in a controller.
  PERMISSIONS = [
    %w[users manage],
    %w[roles manage],
    %w[permissions view],
    %w[audit view],
    %w[settings manage],
    %w[announcements view],
    %w[announcements manage],
    %w[webhooks manage],
    %w[apiKeys manage]
  ].map { |resource, action| { resource:, action: }.freeze }.freeze

  KEYS = PERMISSIONS.map { "#{it[:resource]}.#{it[:action]}" }.freeze

  # Revoking the last holder of these would lock every admin out.
  GUARDED = %w[users.manage roles.manage].freeze

  # Security limits: the API enforces them, the UI displays them.
  PASSWORD_LENGTH = 8..128
  ACCESS_TOKEN_TTL = 15.minutes
  REFRESH_TOKEN_TTL = 7.days
  PASSWORD_RESET_LINK_TTL = 30.minutes
  PASSWORD_RESET_CODE_TTL = 10.minutes
  INVITE_TTL = 7.days
  EMAIL_VERIFICATION_TTL = 24.hours
  TWO_FACTOR_CHALLENGE_TTL = 5.minutes
  MAX_CODE_ATTEMPTS = 5

  def self.known?(resource, action) = KEYS.include?("#{resource}.#{action}")

  # "30 minutes", "1 day", "7 days" for emails.
  def self.humanize(duration)
    [ [ 1.day, "day" ], [ 1.hour, "hour" ], [ 1.minute, "minute" ] ].each do |size, unit|
      next unless duration >= size && (duration % size).zero?
      n = (duration / size).to_i
      return "#{n} #{unit}#{'s' unless n == 1}"
    end
    "#{duration.to_i} seconds"
  end
end
