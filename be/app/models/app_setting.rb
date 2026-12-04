# The single app settings document (row id "app"), stored as camelCase JSON.
# `AppSetting.current` reads it over the defaults as a validated model.
class AppSetting < ApplicationRecord
  ROW_ID = "app"

  # Mirrors AppSettingsSchema in fe/packages/contracts.
  class Document
    include ActiveModel::Model
    include ActiveModel::Attributes

    TEXT = %i[tagline description support_email support_phone logo_url banner_url login_notice email_footer
              address district city province country postal_code].freeze
    PUBLIC = %i[app_name tagline logo_url banner_url support_email login_notice].freeze

    attribute :app_name, :string, default: "Rekanara"
    TEXT.each { attribute it, :string }
    attribute :timezone, :string, default: "Asia/Jakarta"
    attribute :currency, :string, default: "IDR"
    attribute :latitude, :float
    attribute :longitude, :float
    attribute :maintenance_retention_days, :integer, default: 90
    attribute :push_notifications_enabled, :boolean, default: true

    validates :app_name, length: { in: 1..100 }
    validates :timezone, length: { in: 1..64 }
    validates :currency, length: { is: 3 }
    validates :tagline, length: { maximum: 150 }
    validates :description, :email_footer, length: { maximum: 1000 }
    validates :support_phone, length: { maximum: 30 }
    validates :login_notice, length: { maximum: 500 }
    validates :address, length: { maximum: 200 }
    validates :district, :city, :province, :country, length: { maximum: 100 }
    validates :postal_code, length: { maximum: 20 }
    validates :support_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true
    validates :logo_url, :banner_url, format: { with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}i, message: "must be a URL" }, allow_nil: true
    validates :latitude, numericality: { in: -90..90 }, allow_nil: true
    validates :longitude, numericality: { in: -180..180 }, allow_nil: true
    validates :maintenance_retention_days, numericality: { only_integer: true, in: 7..3650 }

    # Builds from camelCase JSON; unknown keys are ignored.
    def self.from_json(hash)
      known = attribute_names
      new(hash.to_h.transform_keys { it.to_s.underscore }.slice(*known))
    end

    # Trims strings and turns empty optionals into nil.
    def normalize!
      self.app_name = app_name.to_s.strip
      self.timezone = timezone.to_s.strip
      self.currency = currency.to_s.strip.upcase
      TEXT.each { public_send("#{it}=", public_send(it)&.strip.presence) }
      self
    end

    def full_address = [ address, district, city, province, country, postal_code ].compact.join(", ")
    def as_json(*) = attributes.transform_keys { it.camelize(:lower) }
    def public_json = as_json.slice(*PUBLIC.map { it.to_s.camelize(:lower) })
  end

  def self.current = Document.from_json(find_by(id: ROW_ID)&.value || {})

  # Replaces the settings and drops branding images no longer referenced.
  def self.replace!(document)
    previous = current
    upsert({ id: ROW_ID, value: document.as_json },
           unique_by: :id, update_only: %i[value])
    %i[logo_url banner_url].each do |field|
      old = previous.public_send(field)
      ObjectStore.remove_owned(old, "branding") if old && old != document.public_send(field)
    end
    AuditLog.record("settings.update", "settings", ROW_ID, before: previous.as_json, after: document.as_json)
    document
  end
end
