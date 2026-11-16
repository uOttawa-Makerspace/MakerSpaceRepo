# frozen_string_literal: true

require "rails_helper"

# The order page reads the order's status history once: the timeline, the current status and the status row the
# staff forms carry all come from that one read, however long the history and whoever is viewing.
RSpec.describe "Job order show page: status queries", type: :request do
  let(:owner) { create(:user, :regular_user) }
  let(:admin) { create(:user, :admin) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    seed_job_types!
  end

  # Every read of the status tables, the ones answered from the query cache too.
  def status_reads
    sqls = []
    callback = ->(*, payload) { sqls << payload[:sql] if payload[:sql].match?(/\ASELECT .*FROM "?job_(order_)?statuses"?[ )]/m) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    sqls
  end

  # An order waiting for staff approval after going back and forth `rounds` times.
  def order_with_history!(rounds)
    order = make_job_order!(owner: owner, status_key: :draft)
    order.job_tasks.create!(title: "Task #1", job_type: JobType.find_by!(name: "3D Print"))
    rounds.times do
      order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
      order.job_order_statuses.create!(job_status: JobStatus.user_approval, user: admin)
    end
    order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
    order
  end

  def html = Nokogiri::HTML(response.body)

  def current_step = html.at_css("li.list-group-item.border-primary strong").text.squish

  it "shows the current status and carries the latest status row in the staff forms" do
    order = order_with_history!(2)
    session_login!(admin)

    get job_order_path(order)

    expect(response).to have_http_status(:ok)
    expect(current_step).to eq(JobStatus.staff_approval.t_name)
    rows = html.css("input[name='status_row_id']").map { |input| input["value"] }
    expect(rows).not_to be_empty
    expect(rows.uniq).to eq([order.job_order_statuses.maximum(:id).to_s])
  end

  %i[owner admin].each do |viewer|
    it "reads the statuses the same number of times for a long history as for a short one, for the #{viewer}" do
      short = order_with_history!(1)
      long = order_with_history!(4)
      session_login!(send(viewer))
      get job_order_path(short) # warm up (caches, constants)

      few = status_reads { get job_order_path(short) }
      many = status_reads { get job_order_path(long) }

      expect(current_step).to eq(JobStatus.staff_approval.t_name)
      expect(many.size).to eq(few.size)
      expect(few.count { |sql| sql.include?("job_order_statuses") }).to eq(1)
    end
  end
end
