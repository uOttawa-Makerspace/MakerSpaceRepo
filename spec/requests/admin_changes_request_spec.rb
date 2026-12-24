# frozen_string_literal: true

require "rails_helper"

# The change history pages: the admin list (filtered, paginated) and the latest changes on the admin user page.
RSpec.describe "Admin change history", type: :request, mutant_expression: "Admin::AdminChangesController*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin, name: "Ada Admin") }
  let(:other_admin) { create(:user, :admin, name: "Otto Admin") }
  let(:member) { create(:user, :regular_user, name: "Mia Member") }
  let(:start) { Time.zone.local(2026, 11, 10, 14, 30) }

  before { block_external_http! }

  def login!(user) = post(login_authentication_path, params: { username_email: user.username, password: password })

  def record(action, at:, subject: member, actor: admin, **details)
    travel_to(at) { subject.record_change!(action, actor, **details) }
  end

  def listed_changes
    Nokogiri::HTML(response.body).css("table.admin-table tbody tr").map { |tr| tr.css("td").map { |td| td.text.squish } }
  end

  describe "GET /admin/change_history" do
    %i[guest regular_user volunteer staff].each do |role|
      it "is refused to #{role == :guest ? 'a guest' : "a signed-in #{role}"}" do
        login!(create(:user, role)) unless role == :guest
        get admin_admin_changes_path
        expect_admin_area_bounce(guest: role == :guest)
      end
    end

    it "lists every change newest first, with the member, the change and who made it" do
      record(:role_changed, at: start, from: "regular_user", to: "staff")
      record(:account_locked, at: start + 1.hour, actor: nil)
      login!(admin)
      get admin_admin_changes_path
      expect(response).to have_http_status(:ok)
      expect(listed_changes).to eq(
        [["November 10, 2026 15:30:00", "Mia Member", "Account locked", "System"],
         ["November 10, 2026 14:30:00", "Mia Member", "Role changed from regular_user to staff", "Ada Admin"]]
      )
    end

    it "filters by kind of change and by who made it" do
      record(:account_locked, at: start)
      record(:account_unlocked, at: start + 1.hour, actor: other_admin)
      record(:account_unlocked, at: start + 2.hours)
      login!(admin)

      get admin_admin_changes_path, params: { kind: "account_unlocked", actor_id: other_admin.id }
      expect(listed_changes.map { |row| [row[2], row[3]] }).to eq([["Account unlocked", "Otto Admin"]])

      get admin_admin_changes_path, params: { kind: "", actor_id: "" }
      expect(listed_changes.size).to eq(3)
    end

    it "lists nothing for an unknown kind or a malformed actor" do
      record(:account_locked, at: start)
      login!(admin)
      get admin_admin_changes_path, params: { kind: "renamed" }
      expect(response.body).to include(I18n.t("admin_changes.empty"))
      get admin_admin_changes_path, params: { actor_id: "abc" }
      expect(response.body).to include(I18n.t("admin_changes.empty"))
    end

    it "lists one member's changes, a deleted member's included, without the member column" do
      record(:account_locked, at: start)
      record(:account_locked, at: start, subject: other_admin)
      User.delete_account!(member, by: admin)
      login!(admin)
      get admin_admin_changes_path, params: { subject_id: member.id }
      expect(response.body).to include("Change history of Mia Member")
      expect(listed_changes.map { |row| row[1] }).to eq(["Account deleted", "Account locked"])
    end

    it "answers 404 for a member who does not exist" do
      login!(admin)
      get admin_admin_changes_path, params: { subject_id: User.unscoped.maximum(:id).to_i + 1000 }
      expect(response).to have_http_status(:not_found)
    end

    it "shows 25 changes a page" do
      26.times { |i| record(:account_locked, at: start + i.minutes) }
      login!(admin)
      get admin_admin_changes_path
      expect(listed_changes.size).to eq(25)
      get admin_admin_changes_path, params: { page: 2 }
      expect(listed_changes).to eq([["November 10, 2026 14:30:00", "Mia Member", "Account locked", "Ada Admin"]])
    end

    it "shows the page in French" do
      record(:account_locked, at: start)
      login!(admin)
      get admin_admin_changes_path, params: { locale: "fr" }
      expect(response.body).to include("Historique des modifications").and include("Compte verrouillé")
    end
  end

  describe "flag changes" do
    before do
      record(:flag_added, at: start, flags: ["late"])
      record(:flag_removed, at: start + 1.minute, flags: ["late"])
      record(:flag_removed, at: start + 2.minutes, flags: %w[keys tools])
      record(:flag_removed, at: start + 3.minutes, flags: [])
      login!(admin)
    end

    def changes_in_words = listed_changes.map { |row| row[2] }
    def kinds_offered = Nokogiri::HTML(response.body).css("select#kind option").map(&:text)

    it "are listed in words and offered by the filter" do
      get admin_admin_changes_path

      expect(changes_in_words).to eq(["Flag removed (it had no text)", "2 flags removed: keys; tools",
                                      "1 flag removed: late", "Flag added: late"])
      expect(kinds_offered).to include("Flag added", "Flag removed")
    end

    it "are listed in French" do
      get admin_admin_changes_path, params: { locale: "fr" }

      expect(changes_in_words).to eq(["Signalement retiré (il n'avait pas de texte)",
                                      "2 signalements retirés : keys; tools",
                                      "1 signalement retiré : late", "Signalement ajouté : late"])
      expect(kinds_offered).to include("Signalement ajouté", "Signalement retiré")
    end
  end

  describe "the admin user page" do
    it "shows the member's latest 20 changes and links to all of them" do
      21.times { |i| record(:account_locked, at: start + i.minutes) }
      login!(admin)
      get admin_user_path(member)
      expect(listed_changes.size).to eq(20)
      expect(listed_changes.first).to eq(["November 10, 2026 14:50:00", "Account locked", "Ada Admin"])
      expect(listed_changes.last.first).to eq("November 10, 2026 14:31:00")
      expect(response.body).to include(admin_admin_changes_path(subject_id: member.id))
    end

    it "says when nothing has been recorded" do
      login!(admin)
      get admin_user_path(member)
      expect(response.body).to include(I18n.t("admin_changes.empty"))
    end

    it "heads the history section with a heading, so it shows in the page outline" do
      login!(admin)
      get admin_user_path(member)
      headings = Nokogiri::HTML(response.body).css("div.change-history h2").map { |h| h.text.strip }
      expect(headings).to eq(["Change history"])
    end
  end
end
