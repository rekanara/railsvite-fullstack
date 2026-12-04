module Api
  module V1
    class ApiKeysController < ApplicationController
      requires_permission "apiKeys.manage"

      def index = render_ok(ApiKey.order(created_at: :desc).map(&:as_json))

      # The plaintext key is in this response only.
      def create
        key = ApiKey.generate!(validated(name: { required: true, trim: true, length: 1..100 })[:name])
        AuditLog.record("api_key.create", "api_key", key.id, after: key.as_json)
        render_created key
      end

      def update
        input = validated(name: { trim: true, length: 1..100 }, isActive: { type: :boolean })
        key = find_key
        key.update!({ name: input[:name], is_active: input[:isActive] }.compact)
        AuditLog.record("api_key.update", "api_key", key.id, after: key.as_json)
        render_ok key
      end

      def destroy
        find_key.destroy!
        AuditLog.record("api_key.delete", "api_key", params[:id])
        head :no_content
      end

      private

      def find_key = ApiKey.find_by(id: uuid_param) || raise(ApiKey::NotFound)
    end
  end
end
