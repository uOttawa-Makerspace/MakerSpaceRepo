# frozen_string_literal: true

require "rails_helper"

# The minimum password length applies where a password is chosen (sign-up, change, reset). Passwords stored before
# the minimum was raised keep working for sign-in, on the web and through the API.
RSpec.describe "Password minimum length",
  type: :request,
  mutant_expression: ["UsersController#create", "UsersController#change_password",
                      "UsersController#reset_password_confirmation", "User#pword="] do
  # Strong apart from their length: no word of a name, username or email, all characters different, not common.
  let(:nine_chars) { "Qz7#kP2v!" }
  let(:ten_chars) { "Qz7#kP2v!m" }
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }

  before { block_external_http! }

  def sign_up(plain)
    attrs = FactoryBot.attributes_for(:user, :regular_user, password: plain, name: "Pat Member")
    post users_path, params: { user: attrs }, as: :json
    attrs
  end

  def sign_in(account, plain)
    post login_authentication_path, params: { username_email: account.username, password: plain }
  end

  def change_password(plain)
    patch change_password_user_path(user.username),
          params: { user: { old_password: password, password: plain, password_confirmation: plain } }
  end

  def reset_password(plain)
    patch reset_password_confirmation_users_path,
          params: { token: user.generate_token_for(:password_reset), password: plain, password_confirmation: plain }
  end

  describe "sign-up" do
    it "refuses a 9-character password as too short and creates nothing" do
      expect { sign_up(nine_chars) }.not_to change(User, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["password"]).to eq(["is too short"])
    end

    it "accepts a 10-character password" do
      attrs = nil
      expect { attrs = sign_up(ten_chars) }.to change(User, :count).by(1)
      expect(response).to have_http_status(:created)
      expect(User.find_by(username: attrs[:username]).authenticate_password(ten_chars)).to be(true)
    end
  end

  describe "password change" do
    before { sign_in(user, password) }

    it "refuses a 9-character password as too short and keeps the old one" do
      change_password(nine_chars)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("is too short")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "accepts a 10-character password" do
      change_password(ten_chars)
      expect(response).to redirect_to(settings_admin_path)
      expect(user.reload.authenticate_password(ten_chars)).to be(true)
    end
  end

  describe "password reset" do
    it "refuses a 9-character password as too short and keeps the old one" do
      reset_password(nine_chars)
      expect(response).to redirect_to(%r{/reset_password_form})
      expect(flash[:alert]).to end_with("Password is too short.")
      expect(user.reload.authenticate_password(password)).to be(true)
    end

    it "accepts a 10-character password" do
      reset_password(ten_chars)
      expect(response).to redirect_to(root_path)
      expect(user.reload.authenticate_password(ten_chars)).to be(true)
    end
  end

  describe "a password set in code (pword=)" do
    it "refuses a 9-character password as too short" do
      user.pword = nine_chars
      expect(user.save).to be(false)
      expect(user.errors[:password]).to eq(["is too short"])
    end

    it "accepts a 10-character password" do
      user.pword = ten_chars
      expect(user.save).to be(true)
      expect(user.reload.authenticate_password(ten_chars)).to be(true)
    end
  end

  # Stored the way an older sign-up left them: only the hash is written, as no current rule would accept them.
  describe "an existing account with a password shorter than the minimum" do
    %w[Qz7#kP2v Qz7#kP2v!].each do |short|
      context "of #{short.length} characters" do
        before { user.update_column(:password, BCrypt::Password.create(short).to_s) } # rubocop:disable Rails/SkipsModelValidations -- a row the validations would refuse

        it "still signs in on the web" do
          sign_in(user, short)
          expect(response).to redirect_to(root_path)
        end

        it "still signs in through the API" do
          post "/api/v1/session", params: { login: user.username, password: short }.to_json,
                                  headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
          expect(response).to have_http_status(:created)
        end

        it "can still save other fields" do
          expect(user.reload.update(name: "Pat Renamed")).to be(true)
        end
      end
    end
  end
end
