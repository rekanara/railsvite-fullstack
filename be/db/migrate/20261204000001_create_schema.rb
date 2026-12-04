# The whole data model in one migration, mirroring the Go backend's
# 00001_init + 00002_fk_indexes (same tables, plural Rails names, uuid keys).
class CreateSchema < ActiveRecord::Migration[8.1]
  def change
    enable_extension "pgcrypto" unless extension_enabled?("pgcrypto")

    create_table :roles, id: :uuid do |t|
      t.string :name, null: false, index: { unique: true }
      t.string :description
      t.boolean :is_system, null: false, default: false
      t.boolean :require_two_factor, null: false, default: false
      t.timestamps
    end

    create_table :permissions, id: :uuid do |t|
      t.string :resource, null: false
      t.string :action, null: false
      t.string :description
      t.timestamps
      t.index %i[resource action], unique: true
    end

    create_table :role_permissions, id: :uuid do |t|
      t.references :role, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :resource, null: false
      t.string :action, null: false
      t.string :scope, null: false
      t.timestamps
      t.index %i[role_id resource action], unique: true
    end

    create_table :users, id: :uuid do |t|
      t.references :role, type: :uuid, null: false, foreign_key: true
      t.string :email, null: false, index: { unique: true }
      t.string :full_name
      t.string :password_hash
      t.string :avatar_key
      t.boolean :is_active, null: false, default: true
      t.boolean :notification_push_enabled, null: false, default: true
      t.datetime :email_verified_at
      t.datetime :deleted_at
      t.datetime :last_login_at
      t.timestamps
    end

    create_table :two_factors, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.text :secret, null: false # Active Record Encryption
      t.datetime :enabled_at
      t.timestamps
    end

    create_table :backup_codes, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :code_digest, null: false
      t.datetime :used_at
      t.timestamps
    end

    # A session is a refresh-token family: one per sign-in, rotated tokens inside.
    create_table :sessions, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :user_agent
      t.string :ip_address
      t.datetime :revoked_at
      t.timestamps
      t.index :user_id, where: "revoked_at IS NULL"
    end

    create_table :refresh_tokens, id: :uuid do |t|
      t.references :session, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :token_digest, null: false, index: { unique: true }
      t.string :replaced_by_digest
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.timestamps
    end

    # One-time tokens: password reset (link or OTP), invite, email verify, 2FA challenge.
    create_table :user_tokens, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :purpose, null: false
      t.string :channel, null: false
      t.string :token_digest, null: false, index: { unique: true }
      t.integer :attempts, null: false, default: 0
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.timestamps
      t.index %i[user_id purpose channel used_at expires_at]
    end

    create_table :announcements, id: :uuid do |t|
      t.references :author, type: :uuid, null: false, foreign_key: { to_table: :users }
      t.string :title, null: false
      t.text :content, null: false
      t.string :image_url
      t.boolean :is_pinned, null: false, default: false
      t.string :status, null: false, default: "published"
      t.datetime :published_at
      t.datetime :notified_at
      t.timestamps
      t.index %i[status is_pinned published_at created_at]
    end

    create_table :attachments, id: :uuid do |t|
      t.references :owner, type: :uuid, null: false, foreign_key: { to_table: :users, on_delete: :cascade }, index: false
      t.string :key, null: false, index: { unique: true }
      t.string :filename, null: false
      t.string :content_type, null: false
      t.integer :size, null: false
      t.timestamps
      t.index %i[owner_id created_at]
    end

    create_table :devices, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :device_id, null: false
      t.string :token, null: false, index: { unique: true }
      t.jsonb :info, null: false, default: {}
      t.timestamps
      t.index %i[user_id device_id], unique: true
    end

    create_table :notifications, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :kind, null: false
      t.string :title, null: false
      t.text :body, null: false
      t.jsonb :data, null: false, default: {}
      t.string :dedupe_key, null: false
      t.datetime :read_at
      t.timestamps
      t.index %i[user_id read_at created_at]
      t.index %i[user_id dedupe_key], unique: true
    end

    create_table :audit_logs, id: :uuid do |t|
      t.uuid :actor_id
      t.string :action, null: false
      t.string :entity_type, null: false
      t.string :entity_id, null: false
      t.jsonb :before
      t.jsonb :after
      t.datetime :created_at, null: false
      t.index :created_at
      t.index %i[actor_id created_at]
      t.index %i[entity_type entity_id created_at]
    end

    create_table :app_settings, id: :string do |t|
      t.jsonb :value, null: false, default: {}
      t.timestamps
    end

    create_table :api_keys, id: :uuid do |t|
      t.string :name, null: false
      t.string :prefix, null: false
      t.string :key_digest, null: false, index: { unique: true }
      t.boolean :is_active, null: false, default: true
      t.datetime :last_used_at
      t.timestamps
    end

    create_table :webhook_events, id: :uuid do |t|
      t.string :provider, null: false
      t.string :event_key, null: false
      t.string :event_type, null: false
      t.jsonb :payload, null: false
      t.string :status, null: false, default: "received"
      t.text :error
      t.datetime :received_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
      t.datetime :processed_at
      t.index %i[provider received_at]
      t.index %i[provider event_key], unique: true
    end
  end
end
