# An error the API answers with a status and a stable machine code.
# Each feature declares its own as constants, e.g.
#
#   EmailTaken = ApiError.define(:conflict, "EMAIL_TAKEN", "Email already in use")
#   raise EmailTaken
#   raise ApiError::Validation, "email: is invalid"   # message becomes the detail
class ApiError < StandardError
  class << self
    attr_reader :status, :code, :default_message

    # Returns a subclass so every raise builds a fresh exception.
    def define(status, code, message)
      Class.new(self) do
        @status = Rack::Utils.status_code(status)
        @code = code
        @default_message = message
      end
    end
  end

  attr_reader :detail

  def initialize(detail = nil, message: nil)
    @detail = detail
    super(message || self.class.default_message)
  end

  def status = self.class.status
  def code = self.class.code

  Validation = define(:bad_request, "VALIDATION_ERROR", "Request validation failed")
  NotAuthenticated = define(:unauthorized, "NOT_AUTHENTICATED", "No authenticated user on request")
  Unauthorized = define(:unauthorized, "UNAUTHORIZED", "Unauthorized")
  NotFound = define(:not_found, "NOT_FOUND", "Not Found")
  RecordNotFound = define(:not_found, "NOT_FOUND", "Record not found")
  Conflict = define(:conflict, "CONFLICT", "Duplicate value")
  ReferenceConflict = define(:conflict, "CONFLICT", "Referenced record is in use or missing")
  PayloadTooLarge = define(:content_too_large, "REQUEST_ENTITY_TOO_LARGE", "Request Entity Too Large")
  TooManyRequests = define(:too_many_requests, "TOO_MANY_REQUESTS", "Too Many Requests")
  Internal = define(:internal_server_error, "INTERNAL_SERVER_ERROR", "Internal Server Error")
  NotReady = define(:service_unavailable, "NOT_READY", "Dependencies unavailable")

  # Object storage, shared by every feature that stores files.
  StorageUnavailable = define(:service_unavailable, "STORAGE_UNAVAILABLE", "Object storage is not configured")
  ImageRequired = define(:bad_request, "IMAGE_REQUIRED", "An image file is required")
  ImageTooLarge = define(:bad_request, "IMAGE_TOO_LARGE", "Image must be 5 MB or smaller")
  InvalidImage = define(:bad_request, "INVALID_IMAGE", "Only JPEG, PNG or WebP images")
end
