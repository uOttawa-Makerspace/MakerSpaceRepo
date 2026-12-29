# frozen_string_literal: true

require "rails_helper"

# The "current space" select (id set_space_id, changed through the space-picker controller) appears on four pages.
# Each page keeps its own classes and wrapper; the select itself is otherwise the same.
RSpec.describe "Current space picker", type: :request, mutant_expression: "StaffAreaController#space_options" do
  let!(:space) { create(:space, name: "Mid space") }
  let!(:other) { create(:space, name: "Alpha space") }
  let!(:admin) { create(:user, :admin, space: space) }

  before { log_in!(admin) }

  def picker
    Nokogiri::HTML(response.body).at_css("select#set_space_id")
  end

  def attrs
    picker.attributes.transform_values(&:value)
  end

  def options
    picker.css("option").map { |o| [o["value"], o.text, o["selected"]] }
  end

  def expected_options
    Space.order(:name).map { |s| [s.id.to_s, s.name, (s.id == space.id ? "selected" : nil)] }
  end

  def base_attrs(klass)
    { "name" => "space_id", "id" => "set_space_id", "aria-label" => I18n.t("common.names.space"),
      "class" => klass, "data-controller" => "space-picker", "data-action" => "change->space-picker#change" }
  end

  it "renders on the question bank with its compact padding class, inside two strong tags" do
    get questions_path
    expect(attrs).to eq(base_attrs("form-select question-space-picker"))
    expect(options).to eq(expected_options)
    expect(picker.parent.name).to eq("strong")
    expect(picker.parent.parent.name).to eq("strong")
  end

  it "renders on the staff dashboard as a large inline select in the heading" do
    get staff_dashboard_index_path
    expect(attrs).to eq(base_attrs("form-select fs-2 w-auto mw-100 d-inline-block"))
    expect(options).to eq(expected_options)
    expect(picker.parent.name).to eq("h1")
  end

  it "renders on the staff dashboard search page inside one strong tag" do
    get "/staff_dashboard/search", params: { query: "nobody" }
    expect(attrs).to eq(base_attrs("form-select"))
    expect(options).to eq(expected_options)
    expect(picker.parent.name).to eq("strong")
  end

  it "renders on the new training session form" do
    get new_staff_training_session_path
    expect(attrs).to eq(base_attrs("form-select fs-3 w-auto mw-100 d-inline-block pe-5 pe-md-0"))
    expect(options).to eq(expected_options)
    expect(picker.parent.name).to eq("strong")
  end

  it "does not read the space list on a staff action that shows no picker" do
    visitor = create(:user, :regular_user)
    create(:lab_session, space: space, user: visitor, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    queries = capture_queries { post staff_dashboard_sign_out_all_users_path }
    expect(response).to redirect_to(staff_dashboard_index_path(space_id: space.id))
    expect(queries.grep(/SELECT "spaces"."name", "spaces"."id"/)).to be_empty
  end
end
