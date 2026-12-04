# Maps exceptions to the error envelope. Unknown errors are logged, sent to
# Sentry and answered as a generic 500, never leaking internals.
module ErrorHandling
  extend ActiveSupport::Concern

  included do
    rescue_from StandardError, with: :render_internal_error
    rescue_from ApiError, with: :render_error
    rescue_from(ActiveRecord::RecordInvalid) { render_validation_error(it.record) }
    rescue_from(ActiveModel::ValidationError) { render_validation_error(it.model) }
    rescue_from(ActiveRecord::RecordNotFound) { render_error ApiError::RecordNotFound.new }
    rescue_from(ActiveRecord::RecordNotUnique) { render_error ApiError::Conflict.new }
    rescue_from(ActiveRecord::InvalidForeignKey) { render_error ApiError::ReferenceConflict.new }
    rescue_from(ActionDispatch::Http::Parameters::ParseError) { render_error ApiError::Validation.new("body: invalid JSON") }
  end

  private

  def render_error(error)
    render json: Envelope.error(error), status: error.status
  end

  def render_validation_error(model)
    render_error ApiError::Validation.new(model.errors.map { "#{it.attribute.to_s.camelize(:lower)}: #{it.message}" }.join("; "))
  end

  def render_internal_error(exception)
    raise exception if Rails.env.test? && ENV["RAISE_ERRORS"]
    Rails.logger.error("unhandled error: #{exception.class}: #{exception.message}\n#{exception.backtrace&.first(10)&.join("\n")}")
    Sentry.capture_exception(exception) if defined?(Sentry) && Sentry.initialized?
    render_error ApiError::Internal.new
  end
end
