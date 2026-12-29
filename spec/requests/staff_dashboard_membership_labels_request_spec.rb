# frozen_string_literal: true

require "rails_helper"

# Each row of the staff dashboard tables names the person's active membership: engineering (a
# faculty tier), community (a student) or external, and nothing without one.
RSpec.describe "Staff dashboard membership labels", type: :request do
  include StaffDashboardSpecHelpers
  include_context "with test cable adapter"

  let!(:space) { create(:space, name: "MTC") }
  let!(:staff) { sign_in_as(:staff, space: space) }
  let(:faculty_tier) { create(:membership_tier, title_en: "Faculty of Engineering", title_fr: "Faculté de génie") }
  let(:engineer) { create(:user, :regular_user) }
  let(:student) { create(:user, :student) }
  let(:external) { create(:user, :regular_user, identity: "community_member") }
  let(:former) { create(:user, :regular_user) }

  def sign_out(user)
    create(:lab_session, user: user, space: space, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
  end

  def label(html, user)
    Nokogiri::HTML(html).at_css("tr[data-user-id='#{user.id}'] td:first-child .text-success")&.text&.strip
  end

  def membership_label(key)
    I18n.t("staff_dashboard.membership.#{key}")
  end

  def check_rows(html)
    shown = [engineer, student, external, former].map { |user| label(html, user) }

    expect(shown).to eq(%i[engineering community external].map { |key| membership_label(key) } + [nil])
  end

  before do
    create(:membership, user: engineer, membership_tier: faculty_tier)
    create(:membership, user: student)
    create(:membership, user: external)
    create(:membership, user: former, start_date: 2.months.ago, end_date: 1.month.ago)
  end

  %i[sign_in_session sign_out].each do |table|
    context "in the table filled by #{table}" do
      before do
        [engineer, student, external, former].each do |user|
          table == :sign_out ? sign_out(user) : sign_in_session(user, space)
        end
      end

      it "is shown on the page" do
        get staff_dashboard_index_path

        expect(response).to have_http_status(:ok)
        check_rows(response.body)
      end

      it "is shown in the broadcast" do
        rows = have_broadcasted_to(StaffDashboardChannel.table_stream(space.id, :en)).from_channel(Turbo::StreamsChannel)
        shown = rows.with { |html| check_rows(html) }

        expect { StaffDashboardChannel.broadcast_table_updates(space.id) }.to shown
      end
    end
  end
end
