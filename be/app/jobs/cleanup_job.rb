# Daily maintenance, scheduled in config/recurring.yml.
class CleanupJob < ApplicationJob
  def perform
    result = Maintenance.cleanup
    Rails.logger.info("maintenance cleanup: #{result.to_json}")
  end
end
