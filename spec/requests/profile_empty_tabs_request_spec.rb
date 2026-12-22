# frozen_string_literal: true

require "rails_helper"

# A profile tab with nothing to list says so as the other project lists do.
RSpec.describe "Profile empty tabs", type: :request, mutant_expression: "UsersController#show" do
  let(:owner) { create(:user, :regular_user, username: "newmember") }

  before { post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" } }

  def sentences
    Nokogiri::HTML(response.body).css("p.text-center.text-body-secondary.fs-5.py-5").map { |p| p.text.strip }
  end

  {
    nil => "newmember doesn't have any repositories yet.",
    "repositories" => "newmember doesn't have any repositories yet.",
    "makes" => "newmember doesn't have any makes yet.",
    "projects_assigned" => "newmember doesn't have any joined projects yet."
  }.each do |tab, sentence|
    it "says so on the #{tab || 'first'} tab" do
      get user_path(owner.username, show: tab)

      expect(sentences).to eq([sentence])
    end
  end

  it "says nothing of the kind on a tab that lists something" do
    create(:repository, owner: owner, users: [owner])

    get user_path(owner.username)

    expect(sentences).to eq([])
  end
end
