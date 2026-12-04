module Api
  module V1
    class PermissionsController < ApplicationController
      requires_permission "permissions.view"

      def index
        render_ok permissions: Policy::PERMISSIONS, resources: Policy::RESOURCES, actions: Policy::ACTIONS, scopes: Policy::SCOPES
      end
    end
  end
end
