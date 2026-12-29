# frozen_string_literal: true

require "rails_helper"

# JobOrder.unfinished: submitted orders still under way, judged by each order's latest status.
RSpec.describe JobOrder, ".unfinished", mutant_expression: "JobOrder.unfinished" do
  include JobOrderSpecHelpers

  let(:owner) { create(:user, :regular_user) }

  it "lists orders past Draft that are neither picked up nor declined" do
    under_way = make_job_order!(owner: owner, status_key: :waiting_processed)
    awaiting_payment = make_job_order!(owner: owner, status_key: :completed)
    make_job_order!(owner: owner, status_key: :draft)
    make_job_order!(owner: owner, status_key: :picked_up)
    make_job_order!(owner: owner, status_key: :declined)

    expect(JobOrder.unfinished).to contain_exactly(under_way, awaiting_payment)
  end

  it "reads the latest status only" do
    order = make_job_order!(owner: owner, status_key: :waiting_processed)
    order.job_order_statuses.create!(job_status: JobStatus.picked_up, user: owner)

    expect(JobOrder.unfinished).not_to include(order)
  end

  it "leaves out a deleted order" do
    order = make_job_order!(owner: owner, status_key: :being_processed)
    order.update_columns(is_deleted: true)

    expect(JobOrder.unfinished).to be_empty
  end
end
