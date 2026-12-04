module Api
  module V1
    module Account
      class ProfilesController < ApplicationController
        def update
          name = validated(fullName: { required: true, trim: true, length: 1..100 })[:fullName]
          current_user.update!(full_name: name)
          AuditLog.record("account.profile.update", "user", current_user.id, after: { id: current_user.id, fullName: name })
          render_ok id: current_user.id, fullName: name
        end
      end
    end
  end
end
