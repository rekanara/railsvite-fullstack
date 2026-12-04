require "rails_helper"

RSpec.describe "Error envelope", type: :request do
  it "answers unknown routes with 401, then 404 once signed in" do
    api :get, "/nope"
    expect_status 401, "UNAUTHORIZED"
    api :get, "/nope", token: admin_token
    expect_status 404, "NOT_FOUND"
  end

  it "answers malformed JSON with 400" do
    api :post, "/auth/login", "{bad"
    expect_status 400, "VALIDATION_ERROR"
    expect(body.dig("error", "detail")).to eq("body: invalid JSON")
  end

  it "hides unexpected errors behind a generic 500" do
    ENV["RAISE_ERRORS"] = nil
    allow(SystemHealth).to receive(:checks).and_raise(RuntimeError, "secret internals")
    api :get, "/health/ready"
    expect_status 500, "INTERNAL_SERVER_ERROR"
    expect(response.body).not_to include("secret internals")
    expect(body.dig("status", "messageInd")).to eq("Terjadi kesalahan server")
  ensure
    ENV["RAISE_ERRORS"] = "1"
  end
end
