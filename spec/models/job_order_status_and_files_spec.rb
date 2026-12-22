# frozen_string_literal: true

require "rails_helper"

# Which status an order is read as having, who its emailed links act for, what waits on the owner, and what an order's
# files, printable invoice and chat give their readers.
RSpec.describe JobOrder, "statuses, links and contents", type: :model,
  mutant_expression: ["JobOrder.from_approval_token",
    "JobOrder.from_pay_token",
    "JobOrder#approval_token",
    "JobOrder#approval_status_marker",
    "JobOrder#awaiting_owner_input?",
    "JobOrder#latest_status",
    "JobOrder#load_status_history",
    "JobOrder#current_status",
    "JobOrder#file_attachments",
    "JobOrder#invoice_tasks",
    "JobOrder#post_chat_message"] do
  include ActiveJob::TestHelper
  include JobOrderSpecHelpers

  before { seed_job_types! }

  let(:owner) { create(:user, :regular_user, name: "Order Owner", email: "owner@example.com") }
  let(:staff) { create(:user, :staff, name: "Shop Staff", email: "staff@example.com") }
  let(:order) { make_job_order!(owner: owner, status_key: :user_approval) }

  def move_to(key, order_to_move = order)
    order_to_move.job_order_statuses.create!(job_status: JobStatus.public_send(key), user: staff)
  end

  def fresh = described_class.find(order.id)

  describe "the emailed links" do
    it "give the order for its own token, and nothing for another purpose or a made-up one" do
      approval = order.approval_token
      pay = order.pay_token

      expect(described_class.from_approval_token(approval)).to eq(order)
      expect(described_class.from_pay_token(pay)).to eq(order)
      expect(described_class.from_approval_token(pay)).to be_nil
      expect(described_class.from_pay_token(approval)).to be_nil
      expect(described_class.from_approval_token("made-up")).to be_nil
      expect(described_class.from_approval_token(nil)).to be_nil
    end

    it "stop working once the order is deleted" do
      approval = order.approval_token
      pay = order.pay_token
      order.update_columns(is_deleted: true)

      expect(described_class.from_approval_token(approval)).to be_nil
      expect(described_class.from_pay_token(pay)).to be_nil
    end

    it "are never live for an order without an owner" do
      order.update_columns(user_id: nil)

      expect(described_class.from_approval_token(fresh.approval_token)).to be_nil
      expect(described_class.from_pay_token(fresh.pay_token)).to be_nil
    end

    it "keep the approval link over a reminder and retire it on a new quote or a return to staff" do
      token = order.approval_token
      move_to(:sent_reminder)
      expect(described_class.from_approval_token(token)).to eq(order)

      move_to(:user_approval)
      expect(described_class.from_approval_token(token)).to be_nil

      newer = fresh.approval_token
      move_to(:staff_approval)
      expect(described_class.from_approval_token(newer)).to be_nil
    end
  end

  describe "the status read" do
    it "waits on the owner while there is a quote to answer or an order to pay" do
      waiting = JobStatus::STATUS_NAMES.keys.select do |key|
        move_to(key)
        fresh.awaiting_owner_input?
      end

      expect(waiting).to eq(%i[user_approval sent_reminder completed])
      expect(create(:job_order, user: owner).awaiting_owner_input?).to be(false)
    end

    it "is read now, whatever the record had loaded and whatever scope the caller is in" do
      stale = fresh
      stale.job_order_statuses.load
      stale.latest_job_order_status
      move_to(:completed)
      other = make_job_order!(owner: owner, status_key: :declined)

      expect(stale.current_status).to eq(JobStatus.completed)
      expect(other.current_status).to eq(JobStatus.declined)
      order.update_columns(is_deleted: true)
      expect(described_class.not_deleted.scoping { stale.current_status }).to eq(JobStatus.completed)
    end

    it "uses a preloaded latest row without reading again" do
      move_to(:completed)
      listed = described_class.includes(latest_job_order_status: :job_status).find(order.id)

      expect(count_queries { expect(listed.latest_status.job_status).to eq(JobStatus.completed) }).to eq(0)
    end

    it "prefers a row not saved yet over the preloaded latest row" do
      listed = fresh
      listed.latest_job_order_status
      listed.job_order_statuses.load
      built = listed.job_order_statuses.build(job_status: JobStatus.paid, user: staff)

      expect(listed.latest_status).to equal(built)
    end

    it "is the highest row of a loaded history" do
      newest = move_to(:completed)
      loaded = fresh
      loaded.job_order_statuses.load

      expect(loaded.latest_status).to eq(newest)
    end

    it "loads the whole history with each status, for the timeline to read without queries" do
      move_to(:completed)
      shown = fresh
      shown.load_status_history

      queries = count_queries(cached: true) do
        expect(shown.job_order_statuses.map { |row| row.job_status.name })
          .to eq(["Waiting for User Approval", "Completed (Waiting for Payment)"])
      end
      expect(queries).to eq(0)
    end
  end

  describe "its files" do
    def attach!(record, name)
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(name), filename: name,
                                                    content_type: "model/x.stl-binary")
      slot = { "JobTaskOption" => "option_file", "JobService" => "files" }.fetch(record.class.name, "user_files")
      ActiveStorage::Attachment.create!(name: slot, record: record, blob: blob)
    end

    it "are the order's, its tasks' and its task options', and no other order's" do
      option = create(:job_option)
      mine = [order, make_job_order!(owner: owner)].map do |each_order|
        task = each_order.job_tasks.create!(title: "Task")
        chosen = task.job_task_options.create!(job_option: option)
        [attach!(each_order, "order.stl"), attach!(task, "task.stl"), attach!(chosen, "option.stl")]
      end.first

      expect(order.file_attachments).to match_array(mine)
    end

    it "leave out another kind of record's file that shares an id with a task or an option" do
      task = order.job_tasks.create!(title: "Task")
      chosen = task.job_task_options.create!(job_option: create(:job_option))
      [task.id, chosen.id].uniq.each { |shared| attach!(create(:job_service, id: shared), "service.stl") }

      expect(order.file_attachments).to be_empty
    end
  end

  describe "the printable invoice's tasks" do
    it "come in creation order with everything they show already loaded" do
      group = create(:job_service_group, job_type: JobType.find_by!(name: "3D Print"), name: "Material")
      service = create(:job_service, job_service_group: group, name: "Nylon")
      polish = create(:job_option, name: "Polish")
      serviced = order.job_tasks.create!(title: "Serviced", job_type: group.job_type, job_service: service)
      serviced.create_job_task_quote!(price: 1, service_price: 2, service_quantity: 1)
              .job_task_quote_options.create!(job_option: polish, price: 3)
      order.job_tasks.create!(title: "Unquoted")
      order.job_tasks.create!(title: "Flat").create_job_task_quote!(price: 1, service_price: 0, service_quantity: 0)
      # an updated row is stored again after the others, so an unordered read now returns the first task last
      serviced.touch
      read_rows_in_stored_order

      tasks = fresh.invoice_tasks

      expect(tasks.map(&:title)).to eq(%w[Serviced Unquoted Flat])
      queries = count_queries(cached: true) do
        shown = tasks.first
        expect([shown.job_service.name, shown.job_service.job_service_group.name]).to eq(%w[Nylon Material])
        expect(shown.job_task_quote.job_task_quote_options.map { |quoted| quoted.job_option.name }).to eq(["Polish"])
        expect(tasks.drop(1).map { |task| task.job_task_quote&.price }).to eq([nil, 1])
      end
      expect(queries).to eq(0)
    end
  end

  describe "a chat message" do
    include_context "with no chat extra recipients"

    def post(text)
      message = nil
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { message = order.post_chat_message(text, staff) }
      [message, ActionMailer::Base.deliveries.flat_map(&:to)]
    end

    it "is saved on the order under its sender and mailed to the others" do
      message, recipients = post("Your part is ready to check")

      expect(order.chat_messages.reload.map { |saved| [saved.message, saved.sender] })
        .to eq([["Your part is ready to check", staff]])
      expect(message).to be_persisted
      expect(recipients).to eq(["owner@example.com"])
    end

    it "is neither saved nor mailed when blank" do
      message, recipients = post("")

      expect(message).not_to be_persisted
      expect(order.chat_messages.reload).to be_empty
      expect(recipients).to be_empty
    end
  end
end
