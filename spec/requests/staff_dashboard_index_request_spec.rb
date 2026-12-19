# frozen_string_literal: true

require "rails_helper"

# GET /staff_dashboard: the page lists who is signed in to the staff member's space and who left
# recently; the JSON answer is what the React staff app reads (see staff_dashboard_json_request_spec.rb
# for the per-user keys).
RSpec.describe "Staff dashboard index",
  type: :request,
  mutant_expression: "StaffDashboardController#index" do
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space, name: "Index Lab") }
  let!(:other_space) { create(:space, name: "Index Elsewhere") }
  let!(:staff) { sign_in_as(:staff, space: space) }

  def page
    Nokogiri::HTML(response.body)
  end

  def row_ids(tbody_selector)
    page.css("#{tbody_selector} tr[data-user-id]").map { |row| row["data-user-id"].to_i }
  end

  describe "the page" do
    let(:here) { create(:user, :regular_user) }
    let(:left) { create(:user, :regular_user) }
    let(:elsewhere) { create(:user, :regular_user) }

    before do
      create(:lab_session, user: here, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
      create(:lab_session, user: left, space: space, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
      create(:lab_session, user: elsewhere, space: other_space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    end

    it "lists in the signed-in table only the users with an open session in this space" do
      get staff_dashboard_index_path

      expect(response).to have_http_status(:ok)
      expect(row_ids("#table-js-signed-in")).to eq([here.id])
    end

    it "lists in the signed-out table the users who left this space recently, and not those still in" do
      get staff_dashboard_index_path

      signed_out = page.css("#staffDashboardSignedOutTable tr").map { |row| row.text.squish }
      expect(signed_out.size).to eq(1)
      expect(signed_out.first).to include(left.email)
      expect(signed_out.first).not_to include(here.email, elsewhere.email)
    end

    it "shows the signed-in count of the space" do
      get staff_dashboard_index_path

      expect(page.at_css("#SpaceUserCount").text.squish).to include("1")
    end
  end

  describe "as JSON, for the React staff app" do
    let(:visitor) { create(:user, :regular_user) }
    let(:neighbour) { create(:user, :regular_user) }

    def space_users
      response.parsed_body["space_users"].to_h { |entry| [entry["id"], entry] }
    end

    before do
      sign_in_session(visitor, space)
      sign_in_session(neighbour, space)
    end

    def certify(user)
      training = create(:training)
      create(:certification, user: user, training: training, training_session: create(:training_session, training: training))
    end

    it "answers the space with its id and name, and the spaces the staff member works in by name" do
      StaffSpace.find_or_create_by!(user: staff, space: other_space)

      get staff_dashboard_index_path, as: :json

      body = response.parsed_body
      expect(body["space"]).to include("id" => space.id, "name" => space.name)
      expect(body["space_list"]).to eq([[other_space.name, other_space.id], [space.name, space.id]].sort_by(&:first))
    end

    it "gives each signed-in user only the fields the staff app reads" do
      create(:cc_money, user: visitor, cc: 10)
      certify(visitor)

      get staff_dashboard_index_path, as: :json

      expect(response.parsed_body["space_users"].size).to eq(2)
      response.parsed_body["space_users"].each do |entry|
        expect(entry.keys).to match_array(
          %w[id username name email flagged certifications signed_safety_sheet membership_status]
        )
      end
      expect(space_users[visitor.id]).to include(
        "username" => visitor.username, "name" => visitor.name, "email" => visitor.email, "flagged" => visitor.flagged
      )
    end

    it "marks only the users with an active membership and a safety sheet of their own" do
      create(:membership, user: visitor, end_date: 10.days.from_now)
      create(:membership, user: neighbour, start_date: 3.months.ago, end_date: 2.months.ago)
      create(:walk_in_safety_sheet, :is_adult, user: neighbour, space: space)
      create(:membership, user: create(:user, :regular_user), end_date: 10.days.from_now)

      get staff_dashboard_index_path, as: :json

      expect(space_users[visitor.id]).to include("membership_status" => true, "signed_safety_sheet" => false)
      expect(space_users[neighbour.id]).to include("membership_status" => false, "signed_safety_sheet" => true)
    end

    it "lists every certification of each user by training name, in one read for all the users" do
      first, second = [visitor, visitor].map { |user| certify(user) }
      third, fourth = [neighbour, neighbour].map { |user| certify(user) }

      get staff_dashboard_index_path, as: :json

      expect(response).to have_http_status(:ok)
      expect(space_users[visitor.id]["certifications"]).to contain_exactly(
        { "id" => first.id, "name" => first.training.name_en }, { "id" => second.id, "name" => second.training.name_en }
      )
      expect(space_users[neighbour.id]["certifications"]).to contain_exactly(
        { "id" => third.id, "name" => third.training.name_en }, { "id" => fourth.id, "name" => fourth.training.name_en }
      )
    end

    it "names a certification earned without a training session 'Unknown'" do
      certification = create(:certification, user: visitor, training_session: nil, training: nil)
      create(:proficient_project_session, user: create(:user, :admin), certification: certification,
                                          proficient_project: create(:proficient_project))

      get staff_dashboard_index_path, as: :json

      expect(space_users[visitor.id]["certifications"]).to eq([{ "id" => certification.id, "name" => "Unknown" }])
    end
  end
end
