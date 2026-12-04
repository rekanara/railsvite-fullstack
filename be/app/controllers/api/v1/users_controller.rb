module Api
  module V1
    # Admin user management.
    class UsersController < ApplicationController
      EXPORT_LIMIT = 10_000
      EXPORT_HEADER = %w[email fullName role status emailVerifiedAt lastLoginAt createdAt].freeze

      requires_permission "users.manage"

      def index
        page, limit, search = pagination
        users = filtered(search)
        total = users.count
        render_page sorted(users).limit(limit).offset((page - 1) * limit).map(&:as_json), total:, page:, limit:
      end

      def export
        _, _, search = pagination
        format = query_in(:format, %w[csv xlsx]) || "csv"
        rows = sorted(filtered(search)).limit(EXPORT_LIMIT).map do |u|
          [ u.email, u.full_name, u.role.name, u.status_label, u.email_verified_at, u.last_login_at, u.created_at ]
        end
        table = [ EXPORT_HEADER, *rows ]
        audit "user.export", "", after: { file: true }
        stamp = Time.current.utc.to_date.iso8601
        if format == "xlsx"
          send_download Spreadsheet.xlsx(table, sheet: "Users"), filename: "users-#{stamp}.xlsx",
            type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        else
          send_download Spreadsheet.csv(table), filename: "users-#{stamp}.csv", type: "text/csv; charset=utf-8"
        end
      end

      def import_template
        send_download Spreadsheet.csv([ %w[email fullName role], [ "jane@example.com", "Jane Doe", "Admin" ] ]),
          filename: "users-import-template.csv", type: "text/csv; charset=utf-8"
      end

      def import_preview = render_ok(uploaded_import.rows.map(&:as_json))

      def import
        result = uploaded_import.import!
        audit "user.import", "", after: result
        render_created result
      end

      # Applies the action to each distinct id; domain errors are collected
      # per id, anything else aborts.
      def bulk
        input = validated(ids: { required: true, type: :array, length: 1..100 },
                          action: { required: true, in: %w[activate deactivate delete restore] })
        ids = input[:ids]
        raise ApiError::Validation, "ids: must be UUIDs" unless ids.all? { it.is_a?(String) && it.match?(ParamValidation::UUID) }

        succeeded, failed = [], []
        users = User.includes(:role).where(id: ids.uniq).index_by(&:id)
        ids.uniq.each do |id|
          user = users[id] or raise User::NotFound
          case input[:action]
          when "delete" then user.soft_delete!(Current.user_id)
          when "restore" then user.restore!
          else user.administer!(Current.user_id, is_active: input[:action] == "activate")
          end
          succeeded << id
        rescue ApiError => e
          failed << { id:, code: e.code, message: e.message }
        end
        result = { succeeded:, failed: }
        audit "user.bulk", "", after: result
        render_ok result
      end

      def show = render_ok(user)

      def create
        input = validated(email: { required: true, email: true }, fullName: { required: true, trim: true, length: 1..100 },
                          roleId: { required: true, uuid: true }, password: { length: Policy::PASSWORD_LENGTH })
        created = User.create_by_admin!(email: input[:email], full_name: input[:fullName], role_id: input[:roleId], password: input[:password])
        audit "user.create", created.id, after: created.as_json
        render_created created
      end

      def update
        input = validated(fullName: { trim: true, length: 1..100 }, roleId: { uuid: true }, isActive: { type: :boolean })
        user.administer!(Current.user_id, full_name: input[:fullName], role_id: input[:roleId], is_active: input[:isActive])
        user.reload
        audit "user.update", user.id, after: user.as_json
        render_ok user
      end

      def invite
        user.reinvite!
        audit "user.invite", user.id
        head :no_content
      end

      def reset_password
        user.reset_password!(validated(password: password_rule)[:password])
        audit "user.reset_password", user.id
        head :no_content
      end

      def destroy
        user.soft_delete!(Current.user_id)
        audit "user.delete", user.id, after: user.as_json
        render_ok user
      end

      def restore
        user.restore!
        audit "user.restore", user.id, after: user.as_json
        render_created user
      end

      private

      def user = @user ||= User.includes(:role).find_by(id: uuid_param) || raise(User::NotFound)

      def audit(action, id, after: nil)
        AuditLog.record(action, "user", id, before: { id: params[:id] }.compact, after:)
      end

      def filtered(search)
        role_id = query_uuid(:roleId)
        deleted = query_in(:deleted, %w[true false]) == "true"
        active = query_in(:isActive, %w[true false])
        users = User.includes(:role)
        users = deleted ? users.trashed : users.kept
        users = users.where(role_id:) if role_id
        users = users.where(is_active: active == "true") if active
        if search
          pattern = "%#{User.sanitize_sql_like(search)}%"
          users = users.where("users.email ILIKE :p OR users.full_name ILIKE :p", p: pattern)
        end
        users
      end

      def sorted(users)
        column = User::SORTABLE.fetch(query_in(:sort, User::SORTABLE.keys) || "createdAt")
        direction = query_in(:order, %w[asc desc]) || "desc"
        order = User.arel_table[column].public_send(direction)
        order = order.nulls_last if %i[full_name last_login_at].include?(column)
        users.order(order, id: direction)
      end

      def uploaded_import
        file = params[:file]
        raise UserImport::Invalid.new(message: "Import file is invalid: file is empty") unless file.respond_to?(:read)
        raise ApiError::PayloadTooLarge if file.size > UserImport::MAX_BYTES
        data = file.read
        raise UserImport::Invalid.new(message: "Import file is invalid: file is empty") if data.empty?
        UserImport.parse(data)
      end
    end
  end
end
