class AuditLog < ApplicationRecord
  # Dropped at any depth before an entry is written.
  SENSITIVE = %w[passwordHash password tokenHash token accessToken refreshToken backupCodes currentPassword
                 newPassword manualKey otpauthUrl key].freeze
  EXPORT_LIMIT = 10_000

  # Records a mutation by the current caller. A failed write is logged, never
  # raised: an audit hiccup must not fail the action.
  def self.record(action, entity_type, entity_id, before: nil, after: nil)
    create!(actor_id: Current.user_id, action:, entity_type:, entity_id: entity_id.to_s,
            before: redact(before), after: redact(after), created_at: Time.current)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.error("audit write failed: #{action}: #{e.message}")
  end

  def self.redact(value)
    return if value.nil?
    strip = lambda do |v|
      case v
      when Hash then v.reject { |k, _| SENSITIVE.include?(k.to_s) }.transform_values(&strip)
      when Array then v.map(&strip)
      else v
      end
    end
    strip.(JSON.parse(value.to_json))
  end

  # Filters: actor_id, user_id (did it or had it done), entity_type,
  # entity_id, action (substring), from (inclusive), to (exclusive).
  scope :filtered, lambda { |f|
    rel = all
    rel = rel.where(actor_id: f[:actor_id]) if f[:actor_id]
    rel = rel.where(entity_type: f[:entity_type]) if f[:entity_type]
    rel = rel.where(entity_id: f[:entity_id]) if f[:entity_id]
    rel = rel.where("action LIKE ?", "%#{sanitize_sql_like(f[:action])}%") if f[:action]
    rel = rel.where("actor_id = :id OR (entity_type = 'user' AND entity_id = :id::text)", id: f[:user_id]) if f[:user_id]
    rel = rel.where(created_at: f[:from]..) if f[:from]
    rel = rel.where(created_at: ...f[:to]) if f[:to]
    rel.order(created_at: :desc, id: :desc)
  }

  def as_json(*)
    { id:, actorUserId: actor_id, action:, entityType: entity_type, entityId: entity_id, before:, after:, createdAt: created_at }
  end
end
