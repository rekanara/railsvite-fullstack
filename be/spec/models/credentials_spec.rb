require "rails_helper"

RSpec.describe "Credential storage" do
  # Hashes from the Nest API (node-argon2) and the Go API must keep working.
  it "verifies node-argon2 hashes and writes the same PHC format" do
    node = "$argon2id$v=19$m=65536,t=3,p=4$sjA8DVcUMg3+41FwKvbd5g$cwktOnespIDRKLsk3tk2TCTAsWcpaZEPMriuuv5bGmk"
    user = User.new(password_hash: node)
    expect(user.password_matches?("Password123!")).to be(true)
    expect(user.password_matches?("wrong")).to be(false)

    user.password = "Password123!"
    expect(user.password_hash).to start_with("$argon2id$v=19$m=65536,t=3,p=4$")
    expect(user.password_matches?("Password123!")).to be(true)
    expect(User.new(password_hash: "garbage").password_matches?("x")).to be(false)
  end

  it "encrypts the TOTP secret at rest" do
    user = create_user("u@test.local")
    two_factor = TwoFactor.enroll!(user)
    raw = TwoFactor.connection.select_value("SELECT secret FROM two_factors WHERE id = #{TwoFactor.connection.quote(two_factor.id)}")
    expect(raw).not_to include(two_factor.secret)
    expect(TwoFactor.find(two_factor.id).secret).to eq(two_factor.secret)
  end

  it "stores refresh and one-time tokens only as peppered digests" do
    user = create_user("u@test.local")
    _session, raw = Session.start!(user, user_agent: "rspec", ip: "127.0.0.1")
    link = UserToken.issue_link!(user, UserToken::INVITE, 1.hour)
    stored = RefreshToken.pluck(:token_digest) + UserToken.pluck(:token_digest)
    expect(stored).not_to include(raw, link)
    expect(stored).to include(Secrets.digest(raw), Secrets.digest(link))
  end
end
