# frozen_string_literal: true

require "rails_helper"

# The same rename sent twice at once, on real second connections (spec/support/held_write.rb): the second one finds
# the name already stored and mails nobody.
RSpec.describe "Admin renames a user, twice at the same moment",
               type: :request,
               mutant_expression: ["Admin::UsersController#rename_user", "Admin::UsersController#update"] do
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(Program, User) }
  let!(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :regular_user, username: "oldhandle") }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  after { delete_created_since_mark(Program, User) }

  def rename_while_another_does(&request)
    other = -> { User.where(id: member.id).update_all(username: "newhandle") }
    perform_enqueued_jobs { while_another_writes(other, &request) }
  end

  def expect_no_mail
    expect(member.reload.username).to eq("newhandle")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "is mailed by the first one only, from the profile page" do
    rename_while_another_does do
      patch rename_user_admin_users_path, params: { id: member.id, rename: "newhandle" }
    end

    expect_no_mail
    expect(flash[:notice]).to eq("The username is unchanged.")
  end

  it "does not wait, on either form, for a row that only refers to the member" do
    while_another_refers_to(member) do
      patch rename_user_admin_users_path, params: { id: member.id, rename: "firsthandle" }
    end
    while_another_refers_to(member) do
      patch admin_user_path(member), params: { user: { name: member.name, username: "nexthandle" } }
    end

    expect(member.reload.username).to eq("nexthandle")
  end

  it "is mailed by the first one only, from the edit form" do
    rename_while_another_does do
      patch admin_user_path(member), params: { user: { name: member.name, username: "newhandle" } }
    end

    expect_no_mail
    expect(response).to redirect_to(edit_admin_user_path(member))
  end
end
