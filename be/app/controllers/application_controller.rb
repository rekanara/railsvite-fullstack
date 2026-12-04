# Every JSON answer goes through the envelope (see Envelope), success or error.
class ApplicationController < ActionController::API
  include ActionController::Cookies
  include ErrorHandling
  include ParamValidation
  include Throttling
  include Authentication
  include Authorization

  wrap_parameters false

  # The catch-all route: unknown paths answer the 404 envelope.
  def route_not_found = raise(ApiError::NotFound)

  private

  # `render_ok user` or `render_ok id: user.id` (keywords become the data hash).
  def render_ok(*data, **fields) = render_envelope(200, data.empty? ? fields : data.first)
  def render_created(*data, **fields) = render_envelope(201, data.empty? ? fields : data.first)
  def render_envelope(code, data) = render(json: Envelope.success(code, data), status: code)

  def render_page(rows, total:, page:, limit:, **extra)
    render json: Envelope.success(200, rows, Envelope.page_meta(total, page, limit, **extra))
  end

  # Downloads go out raw, outside the envelope.
  def send_download(body, filename:, type:)
    send_data body, filename: filename.delete('"'), type:, disposition: "attachment"
  end

  def client_ip = Rails.configuration.app.trust_proxy ? request.remote_ip : request.remote_addr
end
