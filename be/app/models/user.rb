class User < ApplicationRecord
  NotFound = ApiError.define(:not_found, "USER_NOT_FOUND", "User not found")
  EmailTaken = ApiError.define(:conflict, "EMAIL_TAKEN", "Email already in use")
  ModifySelf = ApiError.define(:forbidden, "CANNOT_MODIFY_SELF", "You cannot change your own role or deactivate yourself")
  InvalidRole = ApiError.define(:bad_request, "INVALID_ROLE", "Role does not exist")
  AlreadyActive = ApiError.define(:conflict, "USER_ALREADY_ACTIVE", "User has already accepted the invite")
  Deleted = ApiError.define(:conflict, "USER_DELETED", "User is deleted; restore it first")
  NotDeleted = ApiError.define(:conflict, "USER_NOT_DELETED", "User is not deleted")

  # Argon2id parameters match node-argon2 defaults, so hashes move between
  # this API and the Go/Nest versions in both directions.
  ARGON2 = { t_cost: 3, m_cost: 16, p_cost: 4 }.freeze
  # Keeps login timing equal for unknown users. Never a real credential.
  DUMMY_HASH = "$argon2id$v=19$m=65536,t=3,p=4$7YKz1pWben/1QhI2b4OqEw$3uNsos3EmzAM4vYB90VcRMWZF26F21DJAm1qqM7hlrQ".freeze
  SORTABLE = { "createdAt" => :created_at, "email" => :email, "fullName" => :full_name, "lastLoginAt" => :last_login_at }.freeze

  belongs_to :role
  has_one :two_factor, dependent: :delete
  has_many :backup_codes, dependent: :delete_all
  has_many :sessions, dependent: :delete_all
  has_many :user_tokens, dependent: :delete_all
  has_many :devices, dependent: :delete_all
  has_many :notifications, dependent: :delete_all
  has_many :attachments, foreign_key: :owner_id, dependent: :delete_all

  normalizes :email, with: -> { it.strip.downcase }
  normalizes :full_name, with: -> { it.strip }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }, length: { maximum: 254 }
  validates :full_name, length: { in: 1..100 }, allow_nil: true
  validates :password, length: { in: Policy::PASSWORD_LENGTH }, allow_nil: true

  scope :kept, -> { where(deleted_at: nil) }
  scope :trashed, -> { where.not(deleted_at: nil) }

  attr_reader :password

  def password=(plain)
    @password = plain
    self.password_hash = plain && Argon2::Password.create(plain, **ARGON2)
  end

  def password_matches?(plain)
    password_hash.present? && Argon2::Password.verify_password(plain.to_s, password_hash)
  rescue Argon2::ArgonHashFail
    false
  end

  # Spends the same time as a real check, for unknown emails.
  def self.burn_password(plain) = Argon2::Password.verify_password(plain.to_s, DUMMY_HASH)

  # Active and has accepted the invite (has a password).
  def can_authenticate? = is_active && password_hash.present?
  def invited? = password_hash.nil?
  def deleted? = deleted_at.present?
  def avatar_url = ObjectStore.url(avatar_key)

  def status_label
    return "invited" if invited?
    is_active ? "active" : "inactive"
  end

  def as_json(*)
    {
      id:, email:, fullName: full_name, avatarUrl: avatar_url, roleId: role_id, roleName: role&.name,
      isActive: is_active, invited: invited?, emailVerifiedAt: email_verified_at, deletedAt: deleted_at,
      lastLoginAt: last_login_at, createdAt: created_at
    }
  end

  # Signs the user out everywhere.
  def revoke_sessions!(except: nil)
    sessions.active.where.not(id: except).update_all(revoked_at: Time.current)
  end

  # Admin changes. A role change or deactivation signs the user out in the
  # same transaction; nobody can do that to themselves.
  def administer!(actor_id, full_name: nil, role_id: nil, is_active: nil)
    raise Deleted if deleted?
    revoke = (role_id && role_id != self.role_id) || is_active == false
    raise ModifySelf if revoke && actor_id == id
    raise InvalidRole if role_id && !Role.exists?(role_id)

    transaction do
      update!({ full_name:, role_id:, is_active: }.compact)
      revoke_sessions! if revoke
    end
    self
  end

  # Soft delete plus sign-out; deleting twice is a no-op.
  def soft_delete!(actor_id)
    raise ModifySelf if actor_id == id
    return self if deleted?
    transaction do
      update!(deleted_at: Time.current, is_active: false)
      revoke_sessions!
    end
    self
  end

  def restore!
    raise NotDeleted unless deleted?
    update!(deleted_at: nil, is_active: true)
    self
  end

  def reinvite!
    raise Deleted if deleted?
    raise AlreadyActive unless invited?
    send_invite!
  end

  def reset_password!(new_password)
    transaction do
      update!(password: new_password)
      revoke_sessions!
    end
  end

  # Creates a user; without a password the user is invited by email.
  def self.create_by_admin!(email:, full_name:, role_id:, password: nil)
    raise InvalidRole unless Role.exists?(role_id)
    user = create!(email:, full_name:, role_id:, password:)
    user.send_invite! if user.invited?
    user
  rescue ActiveRecord::RecordNotUnique
    raise EmailTaken
  end

  # Mails a set-password link to a password-less (invited) user.
  def send_invite!
    token = UserToken.issue_link!(self, UserToken::INVITE, Policy::INVITE_TTL)
    AuthMailer.invite(email, token).deliver_later
  end

  def self.accept_invite!(token, full_name:, password:)
    record = UserToken.find_link(UserToken::INVITE, token) or raise UserToken::InvalidToken
    transaction do
      raise UserToken::InvalidToken unless record.use!
      record.user.update!(full_name:, password:, email_verified_at: Time.current)
    end
  end

  # Mails a verify link unless the address is already verified.
  def send_email_verification!
    return if email_verified_at
    token = UserToken.issue_link!(self, UserToken::EMAIL_VERIFY, Policy::EMAIL_VERIFICATION_TTL)
    AuthMailer.verify_email(email, token).deliver_later
  end

  def self.verify_email!(token)
    record = UserToken.find_link(UserToken::EMAIL_VERIFY, token) or raise UserToken::InvalidToken
    transaction do
      raise UserToken::InvalidToken unless record.use!
      record.user.update!(email_verified_at: Time.current)
    end
  end
end
