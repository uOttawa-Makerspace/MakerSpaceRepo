# frozen_string_literal: true

require "rails_helper"

# Sign-up (POST /new) with a real cache, so the email provider-typo hint and the per-domain sign-up count it reads
# behave as in production (the test environment uses the null store, where the count never moves). Whatever the
# hint says, an account that is created stores only a bcrypt hash of the password.
RSpec.describe "Sign-up password storage",
  type: :request,
  mutant_expression: ["UsersController*", "UsersController#create"] do
  let(:password) { "asa32A353#" }
  let(:near_typo_email) { "newcomer#{SecureRandom.hex(3)}@hotmail.ca" }
  let(:typo_hint) { "Did you mean hotmail.com?" }

  before do
    block_external_http!
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
  end

  def sign_up(email, **overrides)
    attrs = FactoryBot.attributes_for(:user, :regular_user, email: email, password: password, **overrides)
    post users_path, params: { user: attrs }, as: :json
  end

  def response_errors
    JSON.parse(response.body)
  end

  def created_account(email)
    User.unscoped.find_by(email: email)
  end

  def expect_stored_as_hash(user)
    expect(BCrypt::Password.valid_hash?(user.password)).to be(true)
    expect(user.reload.authenticate_password(password)).to be(true)
  end

  it "shows the typo hint on the first sign-up with a near-typo domain and creates nothing" do
    expect { sign_up(near_typo_email) }.not_to change(User.unscoped, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response_errors["email"]).to include(a_string_including(typo_hint))
  end

  it "accepts the same domain when it is submitted again, storing the password as a bcrypt hash" do
    sign_up(near_typo_email)
    expect { sign_up(near_typo_email) }.to change(User.unscoped, :count).by(1)
    expect(response).to have_http_status(:created)
    expect_stored_as_hash(created_account(near_typo_email))
  end

  it "stores a bcrypt hash when the domain was submitted once before by someone else" do
    Rails.cache.write("email_domain_hotmail.ca", 1)

    sign_up(near_typo_email)

    expect(created_account(near_typo_email)).to be_present
    expect_stored_as_hash(created_account(near_typo_email))
  end

  it "stores a bcrypt hash after an earlier submit failed the captcha" do
    captcha_passes = false
    allow_any_instance_of(UsersController).to receive(:verify_turnstile) { captcha_passes }
    sign_up(near_typo_email)
    expect(response).to have_http_status(:unprocessable_content)

    captcha_passes = true
    2.times { sign_up(near_typo_email) }

    expect_stored_as_hash(created_account(near_typo_email))
  end

  it "does not let a sign-up that failed the captcha make the domain trusted" do
    allow_any_instance_of(UsersController).to receive(:verify_turnstile).and_return(false)
    2.times { sign_up(near_typo_email) }

    expect(Rails.cache.read("email_domain_hotmail.ca")).to be_nil
  end

  it "shows the field errors along with the captcha error" do
    allow_any_instance_of(UsersController).to receive(:verify_turnstile).and_return(false)
    attrs = FactoryBot.attributes_for(:user, :regular_user, username: "Admin", password: password)

    expect { post users_path, params: { user: attrs } }.not_to change(User.unscoped, :count)
    expect(flash[:alert]).to eq("Captcha error, try again.")
    expect(Nokogiri::HTML(response.body).at_css("#user_username_error").text).to eq("is reserved")
  end

  it "reports a password confirmation that does not match, and creates nothing" do
    expect { sign_up(near_typo_email, password_confirmation: "#{password}x") }.not_to change(User.unscoped, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response_errors["password_confirmation"]).to eq(["Passwords do not match."])
  end

  it "reports a missing password, and creates nothing" do
    expect { sign_up(near_typo_email, password: "") }.not_to change(User.unscoped, :count)
    expect(response_errors["password"]).to include("This field is required.")
  end
end
