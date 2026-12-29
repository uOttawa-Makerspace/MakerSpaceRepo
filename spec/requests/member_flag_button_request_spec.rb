# frozen_string_literal: true

require "rails_helper"

# The button that removes one flag sends the flag's text with the form, not in the address.
RSpec.describe "The remove button of a flag", type: :request do
  let(:staff) { create(:user, :staff) }
  let(:member) { create(:user, :regular_user) }
  let(:text) { %(late;no "tools" & 'gloves', écrit à 5% #1 = ?) }
  let(:other) { "late" }

  before do
    block_external_http!
    member.update_columns(flagged: true, flag_message: "; #{other}; #{text}")
    post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" }
    get user_path(member.username)
  end

  def forms = Nokogiri::HTML(response.body).css("form[action^='#{remove_flag_users_path}']")

  # What the browser sends when the button is pressed.
  def press(form)
    fields = form.css("input[name]").to_h { |input| [input["name"], input["value"]] }
    method = fields.delete("_method")
    public_send(method, form["action"], params: fields)
  end

  it "has no flag text in its address" do
    expect(forms.map { |form| form["action"] })
      .to eq(Array.new(2, remove_flag_users_path(repo_user_id: member.id)))
  end

  it "removes exactly its own flag" do
    press(forms.last)

    expect(response).to redirect_to(user_path(member.username))
    expect(member.reload.flag_message).to eq("; #{other}")
  end
end
