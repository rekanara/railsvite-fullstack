require "rails_helper"

RSpec.describe AppConfig do
  let(:env) do
    { "DATABASE_URL" => "postgres://x", "JWT_ACCESS_SECRET" => "change-me-32-bytes-minimum-secret-value",
      "REFRESH_TOKEN_PEPPER" => "change-me-refresh-pepper" }
  end

  it "accepts the .env.example placeholders outside production only" do
    expect(described_class.load(env.merge("APP_ENV" => "development"))).to be_a(described_class)
    expect { described_class.load(env.merge("APP_ENV" => "production")) }
      .to raise_error(ArgumentError, /JWT_ACCESS_SECRET still has.*REFRESH_TOKEN_PEPPER still has/)
  end

  it "fails fast on missing or weak secrets and bad numbers" do
    expect { described_class.load({}) }.to raise_error(ArgumentError, /DATABASE_URL is required.*JWT_ACCESS_SECRET is required/)
    expect { described_class.load(env.merge("JWT_ACCESS_SECRET" => "short", "THROTTLE_LIMIT" => "many")) }
      .to raise_error(ArgumentError, /THROTTLE_LIMIT must be a number.*at least 32 chars/)
  end
end
