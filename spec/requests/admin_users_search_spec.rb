# frozen_string_literal: true

require "rails_helper"

# The admin user search: the term is matched against name, email and username (or the one column
# picked in the filter), ignoring case, with LIKE wildcards matching literally. Deleted accounts
# are listed too.
RSpec.describe "Admin user search", type: :request, mutant_expression: "Admin::UsersController#search" do
  let(:admin) { create(:user, :admin) }
  let!(:ada) { create(:user, :regular_user, name: "Ada Findable", username: "adafind", email: "ada.mail@example.test") }
  let!(:bob) { create(:user, :regular_user, name: "Bob Other", username: "bobother", email: "bob.mail@example.test") }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  def listed?(user) = response.body.include?(">#{user.username}<")

  def search(term, filter = nil)
    get search_admin_users_path(q: term, filter: filter)
    expect(response).to have_http_status(:ok)
  end

  it "searches name, email and username when no column is picked, ignoring case" do
    ["FINDABLE", "ADA.MAIL", "ADAFIND"].each do |term|
      search(term)
      expect(listed?(ada)).to be(true)
      expect(listed?(bob)).to be(false)
    end
  end

  it "searches only the picked column" do
    search("adafind", "Name")
    expect(listed?(ada)).to be(false)
    search("findable", "Name")
    expect(listed?(ada)).to be(true)
    search("findable", "Email")
    expect(listed?(ada)).to be(false)
    search("ada.mail", "Email")
    expect(listed?(ada)).to be(true)
    search("findable", "Username")
    expect(listed?(ada)).to be(false)
    search("adafind", "Username")
    expect(listed?(ada)).to be(true)
  end

  it "lists a deleted account" do
    ada.update_columns(deleted: true)
    search("adafind")
    expect(listed?(ada)).to be(true)
  end

  it "ignores accents and surrounding spaces in the term" do
    ada.update_columns(name: "Adà Findable")
    search("  ada findable ", "Name")
    expect(listed?(ada)).to be(true)
    expect(listed?(bob)).to be(false)
  end

  it "matches wildcard characters literally" do
    search("%")
    expect(listed?(ada)).to be(false)
    expect(listed?(bob)).to be(false)
    search("_")
    expect(listed?(ada)).to be(false)
  end
end
