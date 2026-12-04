Rails.application.routes.draw do
  # OpenAPI contract and Swagger UI, outside production only.
  unless Rails.configuration.app.production?
    get "api/docs" => "docs#ui"
    get "api/docs-json" => "docs#json"
    get "api/docs-yaml" => "docs#yaml"
  end

  namespace :api, format: false do
    namespace :v1 do
      # Public.
      get "health" => "health#live"
      get "health/live" => "health#live"
      get "health/ready" => "health#ready"
      get "metrics" => "health#metrics"
      get "settings/public" => "settings#public"
      post "webhooks/midtrans" => "webhooks#midtrans"

      scope "auth", controller: :auth do
        post :login
        post "2fa/verify", action: :verify_two_factor
        post "2fa/verify-backup", action: :verify_backup_code
        post :refresh
        post :logout
        get :me
      end
      post "auth/forgot-password" => "passwords#forgot"
      post "auth/reset-password" => "passwords#reset"
      post "auth/accept-invite" => "invitations#accept"
      post "auth/verify-email" => "email_verifications#confirm"

      # Signed in, no permission: self-service.
      namespace :account do
        post "password" => "passwords#update"
        resource :two_factor, path: "two-factor", controller: :two_factor, only: :show do
          %i[setup enable reset disable].each { post it }
          post "backup-codes", action: :backup_codes
        end
        post "verify-email" => "/api/v1/email_verifications#create"
        resources :sessions, only: %i[index destroy]
        delete "sessions" => "sessions#destroy_others"
        get "notifications/preferences" => "notification_preferences#show"
        patch "notifications/preferences" => "notification_preferences#update"
        patch "profile" => "profiles#update"
        resource :avatar, only: :create
      end
      resources :attachments, only: %i[index create destroy]
      resources :notifications, only: :index do
        post :read, on: :member
        post "read-all", on: :collection, action: :read_all
      end
      resources :devices, path: "notifications/devices", param: :device_id, only: %i[create destroy]

      # Signed in + permission (each controller names its permission).
      patch "users/:id" => "users#update"
      resources :users, only: %i[index show create destroy] do
        collection do
          get :export
          get "import-template", action: :import_template
          post "import/preview", action: :import_preview
          post :import
          post :bulk
        end
        member do
          post :invite
          post "reset-password", action: :reset_password
          post :restore
        end
      end
      resources :permissions, only: :index
      patch "roles/:id" => "roles#update"
      resources :roles, only: %i[index show create destroy] do
        put :permissions, on: :member, action: :set_permissions
      end
      resources :audit, controller: :audit_logs, only: :index do
        get :export, on: :collection
      end
      get "settings" => "settings#show"
      put "settings" => "settings#update"
      post "settings/image" => "settings#image"
      patch "announcements/:id" => "announcements#update"
      resources :announcements, only: %i[index show create destroy] do
        collection do
          get :manage, action: :manage_index
          get "manage/:id", action: :manage_show
          post :image
        end
      end
      resources :webhook_events, path: "webhooks/events", only: :index do
        post :replay, on: :member
      end
      resources :api_keys, path: "api-keys", only: %i[index create destroy]
      patch "api-keys/:id" => "api_keys#update"
      get "system/status" => "system#status"
      post "system/maintenance/cleanup" => "system#cleanup"
    end
  end

  match "*path", to: "application#route_not_found", via: :all, format: false
end
