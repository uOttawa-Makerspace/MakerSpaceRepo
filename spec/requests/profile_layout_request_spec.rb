# frozen_string_literal: true

require "rails_helper"

# The repository lists of a profile stand under the tabs for every viewer.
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
end
