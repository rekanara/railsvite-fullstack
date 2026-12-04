module Api
  module V1
    module Account
      class SessionsController < ApplicationController
        def index
          render_ok Session.listing_for(Current.user_id).map { it.as_json(current_id: Current.session_id) }
        end

        def destroy
          session = Session.active.find_by(id: uuid_param, user_id: Current.user_id) or raise Session::NotFound
          session.revoke!
          AuditLog.record("account.session.revoke", "session", session.id)
          head :no_content
        end

        def destroy_others
          current_user.revoke_sessions!(except: Current.session_id)
          AuditLog.record("account.sessions.revoke_others", "session", Current.session_id)
          head :no_content
        end
      end
    end
  end
end
