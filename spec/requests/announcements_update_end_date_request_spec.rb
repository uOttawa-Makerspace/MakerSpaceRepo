# frozen_string_literal: true

require "rails_helper"

# Saving the staff announcement edit form: the browser sends the end date as an empty string when
# it was cleared and as YYYY-MM-DD otherwise; an update that does not mention it leaves it alone.
RSpec.describe "Updating an announcement's end date",
  type: :request,
  mutant_expression: "AnnouncementsController#update" do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin) }
  let(:announcement) { create(:announcement, public_goal: "volunteer", end_date: Date.new(2030, 6, 15)) }

  before do
    stub_request(:get, %r{\Ahttps://simpli\.events/}).to_return(status: 500)
    stub_request(:post, %r{\Ahttps://[^/]+\.myshopify\.com/}).to_return(status: 500)
    post login_authentication_path, params: { username_email: admin.username, password: password }
  end

  def update_announcement(record: announcement, **fields)
    patch announcement_path(record), params: { announcement: fields }
  end

  it "stores a new end date" do
    update_announcement(description: "Updated text", end_date: "2031-01-20")

    expect(response).to redirect_to(announcements_path)
    expect(flash[:notice]).to eq("Announcement updated")
    expect(announcement.reload.end_date).to eq(Date.new(2031, 1, 20))
    expect(announcement.description).to eq("Updated text")
  end

  it "removes the end date when the form sends it empty" do
    update_announcement(description: "Updated text", end_date: "")

    expect(response).to redirect_to(announcements_path)
    expect(flash[:notice]).to eq("Announcement updated")
    expect(announcement.reload.end_date).to be_nil
    expect(announcement.description).to eq("Updated text")
  end

  it "keeps the end date when the form does not send it" do
    update_announcement(description: "Updated text")

    expect(response).to redirect_to(announcements_path)
    expect(flash[:notice]).to eq("Announcement updated")
    expect(announcement.reload.end_date).to eq(Date.new(2030, 6, 15))
    expect(announcement.description).to eq("Updated text")
  end

  it "keeps an end date in the past when the form sends it back unchanged" do
    past = create(:announcement, public_goal: "volunteer", end_date: Date.new(2020, 3, 1))

    update_announcement(record: past, description: "Updated text", end_date: "2020-03-01")

    expect(response).to redirect_to(announcements_path)
    expect(past.reload.end_date).to eq(Date.new(2020, 3, 1))
  end
end
