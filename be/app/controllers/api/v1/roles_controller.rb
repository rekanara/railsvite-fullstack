module Api
  module V1
    class RolesController < ApplicationController
      requires_permission "roles.manage"

      def index
        page, limit, search = pagination
        roles = Role.all
        roles = roles.where("roles.name ILIKE ?", "%#{Role.sanitize_sql_like(search)}%") if search
        total = roles.count
        rows = roles.with_user_count.includes(:role_permissions).order(:name).limit(limit).offset((page - 1) * limit)
        render_page rows.map(&:as_json), total:, page:, limit:
      end

      def show = render_ok(role)

      def create
        input = validated(name: { required: true, trim: true, length: 1..50 }, description: { trim: true, length: 0..200 },
                          requireTwoFactor: { type: :boolean })
        created = Role.create!(name: input[:name], description: input[:description], require_two_factor: input[:requireTwoFactor] || false)
        AuditLog.record("role.create", "role", created.id, before: route_params, after: created.as_json)
        render_created created
      rescue ActiveRecord::RecordNotUnique
        raise Role::NameTaken
      end

      def update
        input = validated(name: { trim: true, length: 1..50 }, description: { trim: true, length: 0..200 },
                          requireTwoFactor: { type: :boolean })
        raise Role::SystemImmutable unless role.rename_allowed?(input[:name])

        changes = { name: input[:name], description: input[:description], require_two_factor: input[:requireTwoFactor] }.compact
        role.update!(changes)
        AuditLog.record("role.update", "role", role.id, before: route_params, after: role.as_json)
        render_ok role
      rescue ActiveRecord::RecordNotUnique
        raise Role::NameTaken
      end

      def destroy
        role.ensure_deletable!
        role.destroy!
        Role.invalidate_grants(role.id)
        AuditLog.record("role.delete", "role", role.id, before: route_params, after: { id: role.id })
        render_ok id: role.id
      end

      def set_permissions
        grants = validated(permissions: { required: true, type: :array, length: 0..200 })[:permissions]
        grants = grants.map do |grant|
          raise ApiError::Validation, "permissions: unknown resource/action/scope" unless grant.is_a?(Hash) &&
            Policy.known?(grant["resource"], grant["action"]) && Policy::SCOPES.include?(grant["scope"])
          grant.to_h.symbolize_keys.slice(:resource, :action, :scope)
        end
        role.replace_permissions!(grants)
        AuditLog.record("role.permissions.set", "role", role.id, before: route_params, after: role.as_json)
        render_ok role
      end

      private

      def role
        @role ||= Role.with_user_count.includes(:role_permissions).find_by(id: uuid_param) or raise Role::NotFound
      end

      def route_params = { id: params[:id] }.compact
    end
  end
end
