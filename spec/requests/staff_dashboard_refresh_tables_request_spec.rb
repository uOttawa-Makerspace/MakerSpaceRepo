# frozen_string_literal: true

require "rails_helper"

# GET /staff_dashboard/refresh_tables: a JSON blob with the signed-in/signed-out
# table rows as rendered HTML plus the "latest sign-in" details (the same keys,
# users/certification/has_membership/expiration_date/is_student/signed_sheet,
# that the staff dashboard's tap-in modal reads). The latest sign-in is the
# first of Space#signed_in_users, which is ordered by sign_out_time DESC.
RSpec.describe "Staff dashboard refresh_tables",
  type: :request,
  mutant_expression: [
    "StaffDashboardController*",
    "StaffDashboardController#refresh_tables",
    "StaffDashboardController#latest_sign_in_details"
  ] do
  include StaffDashboardSpecHelpers

  # A space that asks for a walk-in safety sheet, so each signed-in row checks it.
  let!(:space) { create(:space, name: "MTC") }
  let!(:other_space) { create(:space) }
  let!(:staff) { sign_in_as(:staff, space: space) }

  let(:tier) { create(:membership_tier, title_en: "Community Plus") }
  # "latest": ends last, so it is first in Space#signed_in_users
  let!(:latest) { create(:user, :regular_user, :student, name: "Latest Visitor") }
  let!(:earlier) { create(:user, :regular_user, name: "Earlier Visitor") }
  let!(:gone) { create(:user, :regular_user, name: "Gone Visitor") }
  let!(:elsewhere) { create(:user, :regular_user, name: "Elsewhere Visitor") }

  before do
    create(:lab_session, space: space, user: earlier, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    create(:lab_session, space: space, user: latest, sign_in_time: 30.minutes.ago, sign_out_time: 3.hours.from_now)
    create(:lab_session, space: space, user: gone, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
    create(:lab_session, space: other_space, user: elsewhere, sign_in_time: 30.minutes.ago, sign_out_time: 3.hours.from_now)
  end

  def refresh(params = {})
    get "/staff_dashboard/refresh_tables", params: params
  end

  it "answers JSON with the signed-in users, in sign-out order, as [name, email, username] triples" do
    refresh

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/json")
    expect(json.keys).to match_array(%w[users certification has_membership expiration_date is_student signed_sheet signed_out signed_in])
    expect(json["users"]).to eq([
      [latest.name, latest.email, latest.username],
      [earlier.name, earlier.email, earlier.username]
    ])
  end

  it "describes the latest sign-in: plain visitor has no membership, sheet or certifications" do
    refresh

    expect(json).to include(
      "certification" => [],
      "has_membership" => false,
      "expiration_date" => "",
      "is_student" => true,
      "signed_sheet" => false
    )
  end

  it "describes the latest sign-in: membership expiry, signed walk-in sheet and certifications" do
    membership = create(:membership, user: latest, membership_tier: tier, end_date: 12.days.from_now)
    create(:walk_in_safety_sheet, :is_adult, user: latest, space: space)
    cert = create(:certification, :basic_training, user: latest)
    # the data is about the FIRST signed-in user only: certs of the other visitor are not included
    create(:certification, :"3d_printing", user: earlier)

    refresh

    expect(json["has_membership"]).to be(true)
    expect(json["expiration_date"]).to eq(membership.end_date.to_date.to_s)
    expect(json["is_student"]).to be(true)
    expect(json["signed_sheet"]).to be(true)
    expect(json["certification"]).to eq([[latest.id, [{ "id" => cert.id, "user_id" => latest.id, "name_en" => cert.training.name_en }]]])
  end

  it "renders the tables when the request asks for JSON" do
    get "/staff_dashboard/refresh_tables", headers: { "Accept" => "application/json" }

    expect(response).to have_http_status(:ok)
    expect(json["signed_in"]).to include("data-user-id=#{latest.id}")
    expect(json["signed_out"]).to include(gone.email)
  end

  it "says the latest sign-in is not a student when they are not" do
    outsider = create(:user, :regular_user, name: "Outside Visitor")
    expect(outsider).not_to be_student
    create(:lab_session, space: space, user: outsider, sign_in_time: 10.minutes.ago, sign_out_time: 4.hours.from_now)

    refresh

    expect(json["users"].first).to eq([outsider.name, outsider.email, outsider.username])
    expect(json["is_student"]).to be(false)
  end

  it "does not count another user's walk-in sheet as the latest sign-in's" do
    create(:walk_in_safety_sheet, :is_adult, user: earlier, space: space)

    refresh

    expect(json["signed_sheet"]).to be(false)
  end

  it "reports the membership that ends last, whichever was created first" do
    sooner = create(:membership, user: latest, membership_tier: tier, end_date: 5.days.from_now)
    later = create(:membership, user: latest, membership_tier: create(:membership_tier), end_date: 20.days.from_now)
    expect(sooner.id).to be < later.id

    refresh

    expect(json["expiration_date"]).to eq(later.end_date.to_date.to_s)
  end

  it "renders a signed_in table row per signed-in user of THIS space and none for others" do
    create(:membership, user: latest, membership_tier: tier, end_date: 12.days.from_now)

    refresh

    html = json["signed_in"]
    expect(html).to include("data-user-id=#{latest.id}", "data-user-id=#{earlier.id}")
    expect(html).to include(latest.email, earlier.email, "/#{latest.username}", "/#{earlier.username}")
    expect(html).to include("Has a Community Membership") # latest: student with an active membership
    expect(html.scan("data-user-id=").size).to eq(2)
    expect(html.scan("Did not sign sheet").size).to eq(2)
    expect(html).not_to include(gone.email)
    expect(html).not_to include(elsewhere.email)
    # each row has the sign-out button for that username
    expect(html).to include("dropped_users%5B%5D=#{latest.username}", "dropped_users%5B%5D=#{earlier.username}")
  end

  it "renders the recently signed-out users, with a sign-in button, and not the signed-in ones" do
    refresh

    html = json["signed_out"]
    expect(html).to include('<tbody id="table-js-signed-out">')
    expect(html).to include(gone.email, "added_users%5B%5D=#{gone.username}", "about 1 hour ago at #{space.name}")
    expect(html).not_to include(latest.email)
    expect(html).not_to include(earlier.email)
    expect(html).not_to include(elsewhere.email)
  end

  it "answers 304 with no body when the token is the comma-separated signed-in user ids (nothing changed)" do
    refresh(token: "#{latest.id},#{earlier.id}")

    expect(response).to have_http_status(:not_modified)
    expect(response.body).to be_empty
  end

  # Ids [9_000_001, 7_777_777] and [90_000_017, 777_777] concatenate to the same digits; the token
  # separates ids, so a client holding the first set's token still gets the full payload for the second.
  it "answers the full payload for a different signed-in set whose ids concatenate to the same digits" do
    third_space = create(:space)
    StaffSpace.create!(user: staff, space: third_space)
    staff.update!(space: third_space)
    # explicit ids far above any users_id_seq value (the sequence is not rolled back between examples)
    a = create(:user, :regular_user, id: 9_000_001)
    b = create(:user, :regular_user, id: 7_777_777)
    c = create(:user, :regular_user, id: 90_000_017)
    d = create(:user, :regular_user, id: 777_777)
    expect("#{a.id}#{b.id}").to eq("#{c.id}#{d.id}") # precondition: the two sets collide
    create(:lab_session, space: third_space, user: a, sign_in_time: 1.hour.ago, sign_out_time: 3.hours.from_now)
    create(:lab_session, space: third_space, user: b, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    refresh
    stale_token = "#{a.id}#{b.id}" # the unseparated digits a client may still hold
    expect(json["users"].map(&:last)).to eq([a.username, b.username])

    # the room changes completely: a and b leave, c and d arrive
    LabSession.where(user: [a, b]).update_all(sign_out_time: 1.minute.ago)
    create(:lab_session, space: third_space, user: c, sign_in_time: 30.minutes.ago, sign_out_time: 3.hours.from_now)
    create(:lab_session, space: third_space, user: d, sign_in_time: 30.minutes.ago, sign_out_time: 2.hours.from_now)

    refresh(token: stale_token)

    expect(response).to have_http_status(:ok)
    expect(json["users"].map(&:last)).to contain_exactly(c.username, d.username)
  end

  it "answers the full payload when the token is stale" do
    refresh(token: "#{earlier.id},#{latest.id}") # same ids, wrong order

    expect(response).to have_http_status(:ok)
    expect(json["users"].size).to eq(2)
  end

  it "follows the staff member's space" do
    StaffSpace.create!(user: staff, space: other_space)
    staff.update!(space: other_space)

    refresh

    expect(json["users"]).to eq([[elsewhere.name, elsewhere.email, elsewhere.username]])
    expect(json["signed_out"]).not_to include(gone.email)
  end

  # The dashboard asks for this once its live subscription is confirmed: the same
  # update the table broadcast carries, for the staff member's space.
  describe "as a Turbo Stream" do
    def refresh_stream(params = {})
      get "/staff_dashboard/refresh_tables", params: params, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    # The markup of an element of the dashboard, inside the table the stream replaces.
    def stream_target(target)
      stream = Nokogiri::HTML5.fragment(response.body)
      tables = stream.css("turbo-stream[action='replace'] template").map { |template| Nokogiri::HTML5.fragment(template.inner_html) }
      tables.filter_map { |markup| markup.at_css("##{target}") }.sole.inner_html
    end

    it "replaces the signed-in table, with its count, and the signed-out table of the dashboard" do
      refresh_stream

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      targets = Nokogiri::HTML5.fragment(response.body).css("turbo-stream").map { |stream| [stream["action"], stream["target"]] }
      expect(targets).to eq([%w[replace signed-in-users], %w[replace signed-out-users]])
      expect(stream_target("SpaceUserCount")).to include("2")
      signed_in = stream_target("table-js-signed-in")
      expect(signed_in.scan("data-user-id=").size).to eq(2)
      expect(signed_in).to include(latest.email, earlier.email)
      expect(signed_in).not_to include(gone.email, elsewhere.email)
      signed_out = stream_target("staffDashboardSignedOutTable")
      expect(signed_out).to include(gone.email)
      expect(signed_out).not_to include(latest.email, elsewhere.email)
    end

    it "answers the whole update even when the token matches the signed-in users" do
      refresh_stream(token: "#{latest.id},#{earlier.id}")

      expect(response).to have_http_status(:ok)
      expect(stream_target("table-js-signed-in")).to include(latest.email)
    end

    it "follows the staff member's space" do
      StaffSpace.create!(user: staff, space: other_space)
      staff.update!(space: other_space)

      refresh_stream

      expect(stream_target("table-js-signed-in")).to include(elsewhere.email)
      expect(stream_target("table-js-signed-in")).not_to include(latest.email)
    end

    it "refuses a regular user (redirect to root)" do
      sign_in_as(:regular)
      refresh_stream
      expect(response).to redirect_to(root_path)
    end
  end

  it "refuses a regular user (redirect to root) and a guest (redirect to login)" do
    delete logout_path
    get "/staff_dashboard/refresh_tables"
    expect(response).to have_http_status(:found)
    expect(response.location).to start_with("http://www.example.com/login")

    sign_in_as(:regular)
    get "/staff_dashboard/refresh_tables"
    expect(response).to redirect_to(root_path)
  end

  context "when nobody is signed in to the space" do
    before { LabSession.where(space: space).update_all(sign_out_time: 1.minute.ago) }

    it "does not return certifications of users outside the room" do
      create(:certification, user: create(:user, :regular_user))
      refresh
      expect(json["certification"]).to eq([])
    end

    it "has the same keys as the populated payload" do
      refresh
      empty_keys = json.keys.sort
      create(:lab_session, space: space, user: latest, sign_in_time: 1.minute.ago, sign_out_time: 1.hour.from_now)
      refresh
      expect(json["users"]).not_to be_empty # an occupied room, not the empty payload again
      expect(json.keys.sort).to eq(empty_keys)
    end

    it "answers empty user details and the (empty) tables instead of failing" do
      refresh

      expect(response).to have_http_status(:ok)
      expect(json).to include("users" => [], "has_membership" => false, "expiration_date" => "",
                              "is_student" => false, "signed_sheet" => false)
      expect(json["certification"]).to eq([])
      expect(json["signed_in"]).to be_a(String)
      expect(json["signed_out"]).to be_a(String)
    end
  end
end
