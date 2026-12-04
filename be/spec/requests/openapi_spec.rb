require "rails_helper"

# Every runtime route is documented and every documented route exists.
RSpec.describe "OpenAPI", type: :request do
  it "serves JSON, YAML and the Swagger UI" do
    get "/api/docs-json"
    expect(JSON.parse(response.body)["openapi"]).to eq("3.0.0")
    get "/api/docs-yaml"
    expect(response.body).to include("\nopenapi: 3.0.0\n")
    get "/api/docs"
    expect(response.body).to include("swagger-ui")
  end

  it "matches the routes" do
    spec = JSON.parse(Rails.root.join("config/openapi/openapi.json").read)
    documented = spec["paths"].flat_map do |path, ops|
      (ops.keys & %w[get post put patch delete]).map { "#{it.upcase} #{path}" }
    end
    runtime = Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      next unless path.start_with?("/api/v1/") && !path.include?("*")
      "#{route.verb} #{path.gsub(/:(\w+)/) { "{#{$1}}" }}"
    end
    runtime = runtime.map { it.sub("{device_id}", "{deviceId}") }
    expect(runtime - documented).to be_empty
    expect(documented - runtime).to be_empty
  end
end
