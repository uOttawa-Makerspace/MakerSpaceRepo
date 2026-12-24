# frozen_string_literal: true

require "rails_helper"

# The list of announcements to volunteers, which staff manage: whoever the staff area lets in sees it, whether or
# not they are in the volunteer program themselves.
RSpec.describe "The list of announcements to volunteers",
  type: :request,
  mutant_expression: "AnnouncementsController#index" do
  include VolunteerSpecHelpers

  before do
    create(:announcement, :volunteer, user: create(:user, :admin), description: "Shifts open on Monday")
    create(:announcement, :all, user: create(:user, :admin), description: "Closed over the holidays")
  end

  %i[staff admin].each do |role|
    it "shows them to #{role} outside the volunteer program, without those to other audiences" do
      vol_login!(create(:user, role))
      get announcements_path

      # only the table: the bar on top of every page shows announcements too
      table = Nokogiri::HTML5(response.body).at_css(".sessions-table")
      expect(table.text).to include("Shifts open on Monday")
      expect(table.text).not_to include("Closed over the holidays")
    end
  end

  it "turns away a volunteer who is not staff" do
    volunteer = create(:user, :regular_user)
    create(:program, :volunteer_program, user: volunteer)
    vol_login!(volunteer)
    get announcements_path

    expect(response).to redirect_to(root_path)
  end
end
