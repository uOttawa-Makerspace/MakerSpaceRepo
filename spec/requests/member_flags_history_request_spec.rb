# frozen_string_literal: true

require "rails_helper"

# Staff flag changes from the profile page: nobody removes a flag from their own account, and every added or
# removed flag is in the member's change history with the signed-in person.
RSpec.describe "Member flags on the profile page",
               type: :request,
               mutant_expression: ["UsersController#flag", "UsersController#unflag", "UsersController#remove_flag",
                                   "UsersController#remove_flags_of",
                                   "Flaggable*"] do
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }
  let(:refusal) { "You cannot remove a flag from your own account; another staff member must do it." }

  before { block_external_http! }

  def login!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  def flagged(user) = user.tap { |u| u.update_columns(flagged: true, flag_message: "; late; keys") }
  def stored(user) = user.reload.slice(:flagged, :flag_message).values
  def rows = AdminChange.order(:id).map { |row| [row.subject_id, row.actor_id, row.action, row.details["flags"]] }

  def add(user, text = "tools") = post(flag_users_path, params: { flagged_user: user.id, flag_message: text })
  def remove(user) = put(remove_flag_users_path, params: { repo_user_id: user.id, flag_msg: "late" })
  def clear(user) = post(unflag_users_path, params: { flagged_user: user.id })

  %i[staff admin].each do |role|
    describe "a signed-in #{role} on their own account" do
      let(:own) { flagged(send(role)) }

      before { login!(own) }

      it "may not remove one flag" do
        remove(own)

        expect(response).to redirect_to(user_path(own.username))
        expect(flash[:alert]).to eq(refusal)
        expect(stored(own)).to eq([true, "; late; keys"])
        expect(rows).to eq([])
      end

      it "may not clear the flags" do
        clear(own)

        expect(response).to redirect_to(user_path(own.username))
        expect(flash[:alert]).to eq(refusal)
        expect(stored(own)).to eq([true, "; late; keys"])
        expect(rows).to eq([])
      end

      it "may add a flag, which is recorded" do
        add(own)

        expect(stored(own)).to eq([true, "; late; keys; tools"])
        expect(rows).to eq([[own.id, own.id, "flag_added", ["tools"]]])
      end

      it "sees the flags without the buttons that remove them" do
        get user_path(own.username)

        page = Nokogiri::HTML(response.body)
        expect(page.css("#flag-modal").text).to include("late").and include("keys")
        expect(page.css("form[action^='#{remove_flag_users_path}']")).to be_empty
        expect(page.css("form[action='#{unflag_users_path}']")).to be_empty
        expect(page.css("form[action='#{flag_users_path}']").size).to eq(1)
      end
    end
  end

  it "refuses in French too" do
    login!(flagged(staff))
    post unflag_users_path, params: { flagged_user: staff.id, locale: "fr" }

    expect(flash[:alert]).to eq(
      "Vous ne pouvez pas retirer un signalement de votre propre compte; " \
      "un autre membre du personnel doit le faire."
    )
  end

  describe "staff on another account" do
    before do
      flagged(member)
      login!(staff)
    end

    it "adds a flag once, with one history row" do
      2.times { add(member) }

      expect(stored(member)).to eq([true, "; late; keys; tools"])
      expect(rows).to eq([[member.id, staff.id, "flag_added", ["tools"]]])
    end

    it "removes a flag once, with one history row" do
      2.times { remove(member) }

      expect(flash[:alert]).to be_nil
      expect(stored(member)).to eq([true, "; keys"])
      expect(rows).to eq([[member.id, staff.id, "flag_removed", ["late"]]])
    end

    it "clears the flags once, with one history row naming them all" do
      2.times { clear(member) }

      expect(stored(member)).to eq([false, nil])
      expect(rows).to eq([[member.id, staff.id, "flag_removed", %w[late keys]]])
    end

    it "clears a flag that has no text, and the history says so in both languages" do
      member.update_columns(flagged: true, flag_message: "")
      clear(member)
      login!(admin)

      { "en" => "Flag removed (it had no text)",
        "fr" => "Signalement retiré (il n'avait pas de texte)" }.each do |locale, words|
        get admin_admin_changes_path, params: { locale: locale }

        expect(Nokogiri::HTML(response.body).css("table.admin-table tbody td:nth-child(3)").map(&:text)).to eq([words])
      end
    end

    it "sees the buttons that remove them" do
      get user_path(member.username)

      page = Nokogiri::HTML(response.body)
      expect(page.css("form[action^='#{remove_flag_users_path}']").size).to eq(2)
      expect(page.css("form[action='#{unflag_users_path}']").size).to eq(1)
    end
  end
end
