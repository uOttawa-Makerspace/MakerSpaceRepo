# frozen_string_literal: true

require "rails_helper"

# The order and nesting of a profile's parts: the name first, then the picture, then the tabs, and the
# repositories under the tabs for every viewer.
RSpec.describe "Profile page layout", type: :request, mutant_expression: "UsersController#show" do
  let(:owner) { create(:user, :regular_user) }

  def log_in(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  def doc
    Nokogiri::HTML5(response.body)
  end

  %i[regular_user staff admin].each do |role|
    it "lists the repositories in the column of the tabs for a viewer who is #{role}" do
      log_in(create(:user, role))

      get user_path(owner.username)

      column = doc.at_css("#myTab").parent
      expect(column.css("#myTabContent, #user-show-links").map { |e| e["id"] }).to eq(%w[myTabContent user-show-links])
    end
  end

  it "does the same for a deleted account" do
    log_in(create(:user, :admin))
    owner.update_columns(deleted: true)

    get user_path(owner.username)

    column = doc.at_css("#myTab").parent
    expect(column.css("#user-restore, #user-show-links").map { |e| e["id"] }).to eq(%w[user-restore user-show-links])
  end

  it "reads the name, reputation and membership before the picture and the tabs" do
    owner.update_columns(reputation: 42)
    log_in(owner)

    get user_path(owner.username)

    expect(doc.at_css(".profile-head").text.squish).to include("42 Reputation")
    parts = [".profile-head", "h1.fs-3", "a[href='#{memberships_path}'].rounded-pill"]
    parts += ["img.profile-img", ".profile-work", "#myTab"]
    order = doc.css(parts.join(", "))
               .map { |e| e["id"] || e["class"].to_s.split.first || e.name }
    expect(order).to eq(%w[profile-head fs-3 d-flex profile-img profile-work myTab])
  end
end
