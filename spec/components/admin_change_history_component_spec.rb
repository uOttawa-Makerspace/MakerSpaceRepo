# frozen_string_literal: true

require "rails_helper"

RSpec.describe AdminChangeHistoryComponent, type: :component do
  let(:member) { create(:user, :regular_user, name: "Member Person") }
  let(:admin) { create(:user, :admin, name: "Admin Person") }

  def render_history(show_subject:)
    render_inline(described_class.new(changes: member.admin_changes.newest_first, show_subject: show_subject))
  end

  it "lists each change with who made it, and names a change made by no one as the system" do
    member.record_change!(:account_locked, admin)
    member.record_change!(:account_unlocked, nil)

    render_history(show_subject: false)

    rows = page.all("tbody tr").map { |row| row.all("td").map(&:text).map(&:strip).drop(1) }
    expect(rows).to eq([["Account unlocked", "System"], ["Account locked", "Admin Person"]])
    expect(page).to have_link("Admin Person", href: "/admin/users/#{admin.id}")
    expect(page).to have_no_css("th", text: "Member")
  end

  it "names the member of each change when asked to, and marks a deleted member" do
    gone = create(:user, :regular_user, name: "Gone Person", deleted: true)
    gone.record_change!(:account_locked, admin)

    render_inline(described_class.new(changes: AdminChange.where(subject: gone), show_subject: true))

    expect(page).to have_css("th", text: "Member")
    expect(page).to have_link("Gone Person", href: "/admin/users/#{gone.id}")
    expect(page).to have_css("tbody td span.badge", text: "Deleted")
  end

  it "says when nothing has been recorded" do
    render_history(show_subject: true)

    expect(page).to have_text("No change has been recorded.")
    expect(page).to have_no_css("table")
  end

  it "says it in French" do
    member.record_change!(:account_locked, nil)

    I18n.with_locale(:fr) { render_history(show_subject: false) }

    expect(page).to have_css("td", text: "Compte verrouillé")
    expect(page).to have_css("td", text: "Système")
  end
end
