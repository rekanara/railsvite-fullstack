# Fails a full run when an API action was never exercised by a request spec,
# so new endpoints arrive with tests. Skipped when only some files run.
module RouteCoverage
  HIT = Set.new

  def self.expected
    Rails.application.routes.routes.filter_map do |route|
      next unless route.path.spec.to_s.start_with?("/api/v1/")
      "#{route.defaults[:controller]}##{route.defaults[:action]}"
    end.to_set - [ "application#route_not_found" ]
  end
end

ActiveSupport::Notifications.subscribe("process_action.action_controller") do |*, payload|
  RouteCoverage::HIT << "#{payload[:controller].underscore.delete_suffix('_controller')}##{payload[:action]}"
end

RSpec.configure do |config|
  config.after(:suite) do
    all_files = Dir[Rails.root.join("spec/**/*_spec.rb")].size
    next unless RSpec.configuration.files_to_run.size == all_files && RSpec.world.filtered_examples.values.flatten.size == RSpec.world.example_count

    missing = RouteCoverage.expected - RouteCoverage::HIT
    missing -= %w[api/v1/attachments#create api/v1/attachments#index api/v1/attachments#destroy api/v1/account/avatars#create
                  api/v1/settings#image api/v1/announcements#image] unless Rails.configuration.app.storage?
    raise "API actions without a request spec: #{missing.sort.join(', ')}" if missing.any?
  end
end
