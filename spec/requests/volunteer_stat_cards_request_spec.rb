# frozen_string_literal: true

require "rails_helper"

# The number cards at the top of the volunteer pages: what each says, its icon and its colours.
RSpec.describe "Volunteer number cards", type: :request do
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let(:task) { create(:volunteer_task, cc: 12, hours: 3.5) }

  # [label, value, icon, circle background, value colour] for each card, in page order.
  def number_cards
    Nokogiri::HTML(response.body).css(".row.g-3.mb-4 > div > .card > .card-body").map { |body| read_card(body) }
  end

  def read_card(body)
    value = body.at_css("h2, .h2")
    circle = body.at_css(".rounded-circle")
    label = body.at_css("h6, .h6").xpath("text()").text.squish # without what only a screen reader gets
    [label, value.text.squish, circle.at_css("i")["class"][/fa-(?!solid|regular)[\w-]+/],
     circle["class"][/\bbg-[\w-]+/], value["class"][/text-(body-emphasis|success|warning-emphasis)/]]
  end

  def join(state_task = task)
    create(:volunteer_task_join, :active, user: volunteer, volunteer_task: state_task)
  end

  before { vol_login!(volunteer) }

  it "gives the volunteer's totals on My Stats" do
    create(:cc_money, user: volunteer, cc: 37)
    create(:volunteer_hour, user: volunteer, volunteer_task: task, approval: true, total_time: 2.5)
    create_list(:volunteer_task_request, 2, :approved, user: volunteer, volunteer_task: task)

    get my_stats_volunteers_path

    expect(number_cards).to eq(
      [["Total CCs", "37", "fa-coins", "bg-warning-subtle", "text-body-emphasis"],
       ["Hours Logged", "2.5", "fa-clock-rotate-left", "bg-primary-subtle", "text-body-emphasis"],
       ["Approved Tasks", "2", "fa-circle-check", "bg-success-subtle", "text-body-emphasis"],
       ["Certifications", "0", "fa-award", "bg-info-subtle", "text-body-emphasis"]]
    )
  end

  it "counts the volunteer's own tasks on My Tasks" do
    join
    join(create(:volunteer_task, status: "completed", cc: 5, hours: 1))

    get my_tasks_volunteer_tasks_path

    expect(number_cards).to eq(
      [["In Progress", "1", "fa-spinner", "bg-success-subtle", "text-body-emphasis"],
       ["Completed", "1", "fa-circle-check", "bg-primary-subtle", "text-success"],
       ["Total Hours", "4.5", "fa-clock", "bg-info-subtle", "text-body-emphasis"],
       ["Total CCs", "17", "fa-coins", "bg-warning-subtle", "text-body-emphasis"]]
    )
  end

  it "counts the tasks by state on the task list" do
    create_list(:volunteer_task, 3)
    join
    create_list(:volunteer_task, 2, status: "completed")

    get volunteer_tasks_path

    expect(number_cards).to eq(
      [["Available Tasks", "3", "fa-door-open", "bg-success-subtle", "text-body-emphasis"],
       ["In Progress", "1", "fa-hourglass-half", "bg-warning-subtle", "text-body-emphasis"],
       ["Completed", "2", "fa-circle-check", "bg-secondary-subtle", "text-body-emphasis"]]
    )
  end

  it "counts the requests on the requests page" do
    create_list(:volunteer_task_request, 2, :not_processed, user: volunteer, volunteer_task: task)
    create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)

    get volunteer_task_requests_path

    expect(number_cards).to eq(
      [["Total Requests", "3", "fa-list-check", "bg-primary-subtle", "text-body-emphasis"],
       ["Pending Review", "2", "fa-hourglass-half", "bg-warning-subtle", "text-warning-emphasis"],
       ["Processed History", "1", "fa-circle-check", "bg-success-subtle", "text-success"]]
    )
  end
end
