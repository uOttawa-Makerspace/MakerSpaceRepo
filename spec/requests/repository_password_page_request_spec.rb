# frozen_string_literal: true

require "rails_helper"

# The password page of a private project opens it only for the stored password, typed in the box.
RSpec.describe "A private project's password page", type: :request,
  mutant_expression: ["RepositoriesController#pass_authenticate", "Repository#opened_by?"] do
  let(:owner) { create(:user, :regular_user) }
  let!(:secret) { create(:repository, :private, owner: owner, users: [owner]) }

  def store(words)
    secret.update_columns(password: BCrypt::Password.create(words))
  end

  def submit(parameters)
    post pass_authenticate_repository_path(owner.username, secret.id), params: parameters
  end

  def form = password_entry_repository_path(owner.username, secret.id)

  def expect_closed
    get repository_path(owner.username, secret.id)
    expect(response).to redirect_to(form)
  end

  def expect_refusal
    expect(response).to redirect_to(form)
    expect(flash[:alert]).to eq("Incorrect password. Try again!")
    expect_closed
  end

  def expect_open
    expect(flash[:notice]).to eq("Success")
    get repository_path(owner.username, secret.id)
    expect(response).to have_http_status(:ok)
  end

  {
    "nothing typed" => { password: "" },
    "no password sent" => {},
    "a list" => { password: ["open-sesame"] },
    "an empty list" => { password: [""] },
    "a hash" => { password: { words: "open-sesame" } },
    "text with a NUL character" => { password: "open\u0000sesame" },
    "other words" => { password: "nope" }
  }.each do |name, parameters|
    it "refuses #{name}" do
      store("open-sesame")
      submit(parameters)
      expect_refusal
    end
  end

  it "opens for the stored password" do
    store("open-sesame")
    submit(password: "open-sesame")
    expect_open
  end

  it "counts spaces as typed" do
    store("   ")
    submit(password: "   ")
    expect_open
  end
end
