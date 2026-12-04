# The OpenAPI contract (config/openapi/openapi.json) and Swagger UI.
# Routed only outside production.
class DocsController < ActionController::API
  SPEC_PATH = Rails.root.join("config/openapi/openapi.json")

  def json = render(body: spec, content_type: "application/json; charset=utf-8")
  def yaml = render(body: YAML.dump(JSON.parse(spec)), content_type: "application/yaml; charset=utf-8")

  def ui
    render html: <<~HTML.html_safe
      <!doctype html><html><head><meta charset="utf-8"/><title>Railsvite Fullstack API</title>
      <link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui.css"/></head>
      <body><div id="swagger-ui"></div>
      <script src="https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui-bundle.js"></script>
      <script>SwaggerUIBundle({ url: "/api/docs-json", dom_id: "#swagger-ui" })</script></body></html>
    HTML
  end

  private

  def spec = @spec ||= File.read(SPEC_PATH)
end
