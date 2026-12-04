require "rails_helper"

RSpec.describe PushClient do
  let(:key) { OpenSSL::PKey::RSA.new(2048) }
  let(:account) do
    { "project_id" => "p1", "private_key" => key.to_pem, "client_email" => "x@p1.iam.gserviceaccount.com",
      "token_uri" => "https://oauth2.googleapis.com/token" }
  end
  let(:send_url) { "https://fcm.googleapis.com/v1/projects/p1/messages:send" }

  before do
    stub_request(:post, account["token_uri"]).to_return(body: { access_token: "at", expires_in: 3600 }.to_json)
  end

  def message_for(token) = ->(req) { JSON.parse(req.body).dig("message", "token") == token }

  it "sends one message per token and reports only unregistered tokens as dead" do
    stub_request(:post, send_url).with(&message_for("ok")).to_return(status: 200, body: "{}")
    stub_request(:post, send_url).with(&message_for("dead"))
      .to_return(status: 404, body: { error: { status: "NOT_FOUND", details: [ { errorCode: "UNREGISTERED" } ] } }.to_json)
    stub_request(:post, send_url).with(&message_for("bad"))
      .to_return(status: 400, body: { error: { status: "INVALID_ARGUMENT", message: "bad data payload" } }.to_json)
    stub_request(:post, send_url).with(&message_for("flaky")).to_return(status: 500)

    dead = described_class.new(account).send_to(%w[ok dead bad flaky], title: "T", body: "B", image_url: "http://img", data: { "id" => "1" })

    expect(dead).to eq([ "dead" ])
    expect(a_request(:post, send_url).with(headers: { "Authorization" => "Bearer at" }) { |req|
      JSON.parse(req.body)["message"] == { "token" => "ok", "notification" => { "title" => "T", "body" => "B", "image" => "http://img" }, "data" => { "id" => "1" } }
    }).to have_been_made.once
    expect(a_request(:post, account["token_uri"])).to have_been_made.once # token cached
  end

  it "is disabled without a service account, and needs a project id" do
    expect(described_class.instance).to be_nil
    expect { described_class.new(account.except("project_id")) }.to raise_error(ArgumentError, /project_id/)
  end
end
