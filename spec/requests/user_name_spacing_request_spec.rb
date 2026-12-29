# frozen_string_literal: true

require "rails_helper"

# The forms that take a name as free text store it without extra spaces.
RSpec.describe "The name a form stores", type: :request do
  include ContentSpecHelpers

  let(:untidy) { "  Ann \r\n Marie   Lee " }
  let(:member) { create(:user, :regular_user) }

  before { block_external_http! }

  it "is tidy from the sign-up form" do
    attrs = FactoryBot.attributes_for(:user, :regular_user, password: "asa32A353#", name: untidy)

    post users_path, params: { user: attrs }

    expect(User.find_by!(username: attrs[:username]).name).to eq("Ann Marie Lee")
  end

  it "is tidy from the profile settings" do
    content_login!(member)

    patch user_path(member.username), params: { user: { name: untidy } }

    expect(member.reload.name).to eq("Ann Marie Lee")
  end

  it "is tidy from the admin's user form" do
    content_sign_in_as(:admin)

    patch admin_user_path(member), params: { user: { name: untidy } }

    expect(member.reload.name).to eq("Ann Marie Lee")
  end
end
