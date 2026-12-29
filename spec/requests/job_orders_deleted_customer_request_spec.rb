# frozen_string_literal: true

require "rails_helper"

# Staff actions on the order of a customer whose account was deleted: the change is saved, staff get the usual answer
# with a line saying that no mail went out, and the customer is mailed nothing. A live customer's mail is pinned beside
# each.
RSpec.describe "JobOrders of a deleted customer", type: :request,
                                                  mutant_expression: [
                                                    "JobOrdersController*", "JobOrdersController#processed",
                                                    "JobOrdersController#paid", "JobOrdersController#decline_quote",
                                                    "JobOrdersController#queue_quote_mail",
                                                    "JobOrdersController#completion_mail",
                                                    "JobOrdersController#send_completion_mail",
                                                    "JobOrdersController#send_reminder_email",
                                                    "JobOrdersController#warn_customer_not_mailed",
                                                    "JobOrdersController#user_approval"
                                                  ] do
  include ActiveJob::TestHelper

  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    ActionMailer::Base.deliveries.clear
    session_login!(staff)
  end

  def order_at(status_key, price: 0)
    make_job_order!(owner: owner, status_key: status_key).tap do |order|
      task = order.job_tasks.create!(title: "Task #1")
      task.build_job_task_quote(price:, service_price: 0, service_quantity: 0).save!
    end
  end

  def status_of(order)
    order.reload.job_order_statuses.order(:id).last.job_status.name
  end

  def delivered
    ActionMailer::Base.deliveries
  end

  def not_mailed
    I18n.t("job_orders.alerts.no_email_customer_deleted")
  end

  def updated_notice(order)
    I18n.t("job_orders.alerts.updated_job_status_to_x", status: order.latest_status.job_status.t_name)
  end

  {
    "completing with the completion mail" => {
      from: :being_processed, price: 10, to: "Completed (Waiting for Payment)",
      action: lambda do |order|
        patch job_order_processed_path(order), params: { completed: "true", send_email: "true", message: "" }
      end
    },
    "completing a free order" => {
      from: :being_processed, price: 0, to: "Paid (Waiting for Pick-Up)",
      action: ->(order) { patch job_order_processed_path(order), params: { completed: "true" } }
    },
    "marking paid" => {
      from: :completed, price: 10, to: "Paid (Waiting for Pick-Up)",
      action: ->(order) { patch job_order_paid_path(order), params: { paid: "true" } }
    },
    "declining" => {
      from: :staff_approval, price: 10, to: "Declined",
      action: lambda do |order|
        patch job_order_quote_path(order), params: { approved: "false", status_row_id: order.latest_status.id }
      end
    },
    "quoting" => {
      from: :staff_approval, price: 10, to: "Waiting for User Approval",
      action: lambda do |order|
        task = order.job_tasks.first
        patch job_order_quote_path(order), params: { approved: "true", status_row_id: order.latest_status.id,
                                                     "job_task_quote_price_#{task.id}" => "12",
                                                     "task_#{task.id}_service_qty" => "0",
                                                     "task_#{task.id}_service_price" => "0" }
      end
    }
  }.each do |name, step|
    context "when #{name}" do
      let(:order) { order_at(step[:from], price: step[:price]) }

      def act(step)
        perform_enqueued_jobs { instance_exec(order, &step[:action]) }
      end

      it "mails a live customer" do
        act(step)
        expect(delivered.map(&:to)).to eq([[owner.email]])
        expect(flash[:alert_yellow]).to be_nil
      end

      it "saves the change, answers as usual and mails nobody once the account is deleted" do
        order
        owner.soft_delete!
        act(step)
        expect(response).to redirect_to(job_order_path(order.id))
        expect(flash[:alert]).to be_nil
        expect(flash[:notice]).to eq(updated_notice(order))
        expect(flash[:alert_yellow]).to eq(not_mailed)
        expect(status_of(order)).to eq(step[:to])
        expect(delivered).to be_empty
      end
    end
  end

  it "records a reminder for a deleted customer and says that no mail went out" do
    order = order_at(:user_approval, price: 10)
    owner.soft_delete!
    patch job_order_resend_quote_email_path(order)
    expect(response).to redirect_to(job_order_path(order.id))
    expect(flash[:alert]).to be_nil
    expect(flash[:alert_yellow]).to eq(not_mailed)
    expect(delivered).to be_empty
  end

  # Staff can answer a waiting quote for the customer. The team is told, the customer's confirmation is dropped, and
  # staff get the usual notice and a line that the customer was not emailed.
  {
    "approve" => ["true", "Waiting to be Processed", "A user has approved a Job Order"],
    "reject" => ["false", "Declined", "A user has declined a Job Order"]
  }.each do |button, (approved, status, subject)|
    it "lets staff #{button} a waiting quote of a deleted customer, mailing the team only" do
      order = order_at(:user_approval, price: 10)
      owner.soft_delete!
      patch job_order_user_approval_path(order), params: { approved: }
      expect(response).to redirect_to(job_order_path(order.id))
      expect(status_of(order)).to eq(status)
      expect(delivered.map { |mail| [mail.to, mail.subject] }).to eq([[["makerspace@uottawa.ca"], subject]])
      expect(flash[:notice]).to eq(updated_notice(order))
      expect([flash[:alert], flash[:alert_yellow]])
        .to eq([nil, "The customer was not emailed: their account was deleted."])
    end

    it "lets staff #{button} a live customer's quote without a word about mail" do
      order = order_at(:user_approval, price: 10)
      perform_enqueued_jobs { patch job_order_user_approval_path(order), params: { approved: } }
      expect(status_of(order)).to eq(status)
      expect(delivered.map(&:to)).to contain_exactly(["makerspace@uottawa.ca"], [owner.email])
      expect(flash[:alert_yellow]).to be_nil
    end

    it "lets staff #{button} the quote of an order that never named an account without a word about mail" do
      order = order_at(:user_approval, price: 10)
      order.update_columns(user_id: nil)
      patch job_order_user_approval_path(order), params: { approved: }
      expect(status_of(order)).to eq(status)
      expect(flash[:alert_yellow]).to be_nil
    end
  end

  it "says in French that the customer was not emailed" do
    order = order_at(:user_approval, price: 10)
    owner.soft_delete!
    patch job_order_user_approval_path(order, locale: "fr"), params: { approved: "true" }
    expect(flash[:alert_yellow]).to eq("Le client n'a pas reçu de courriel : son compte a été supprimé.")
  end

  it "adds no line to the page behind the mailed link" do
    order = order_at(:user_approval, price: 10)
    token = order.approval_token
    owner.soft_delete!
    patch user_magic_approval_confirmation_job_orders_path, params: { token:, approved: "true" }
    # The link acts as the customer, who is gone, so nothing is decided.
    expect(status_of(order)).to eq("Waiting for User Approval")
    expect(flash[:alert_yellow]).to be_nil
  end

  def body_of(mail)
    (mail.html_part || mail).body.decoded
  end

  def complete(order, **params)
    perform_enqueued_jobs { patch job_order_processed_path(order), params: { completed: "true", **params } }
  end

  it "sends the quote, not a reminder, to the customer with the comment staff typed" do
    order = order_at(:staff_approval, price: 10)
    task = order.job_tasks.first
    perform_enqueued_jobs do
      patch job_order_quote_path(order), params: { approved: "true", status_row_id: order.latest_status.id,
                                                   user_comments: "Only the blue filament",
                                                   "job_task_quote_price_#{task.id}" => "12",
                                                   "task_#{task.id}_service_qty" => "0",
                                                   "task_#{task.id}_service_price" => "0" }
    end
    quote = delivered.find { |mail| mail.subject.include?("has been approved") }
    expect([quote.to, quote.subject.include?("##{order.id}")]).to eq([[owner.email], true])
    expect(body_of(quote)).to include("Only the blue filament")
    expect(body_of(quote)).not_to include("This is a reminder")
  end

  { "with a price to pay" => 10, "that is free" => 0 }.each do |kind, price|
    it "puts the message staff typed into the completion mail of an order #{kind}" do
      order = order_at(:being_processed, price:)
      complete(order, send_email: "true", message: "Come to the side door")
      expect(delivered.map(&:to)).to eq([[owner.email]])
      expect(delivered.first.subject).to include("##{order.id}")
      expect(body_of(delivered.first)).to include("Come to the side door")
    end
  end

  it "sends the standard completion mail when the form carries no message" do
    complete(order_at(:being_processed, price: 10), send_email: "true")
    expect(delivered.map(&:to)).to eq([[owner.email]])
  end

  it "sends no completion mail when staff did not ask for one" do
    order = order_at(:being_processed, price: 10)
    complete(order)
    expect(response).to redirect_to(job_order_path(order.id))
    expect(status_of(order)).to eq("Completed (Waiting for Payment)")
    expect(delivered).to be_empty
  end

  it "reminds a live customer about their own order" do
    order = order_at(:user_approval, price: 10)
    patch job_order_resend_quote_email_path(order)
    expect(delivered.map(&:to)).to eq([[owner.email]])
    expect(body_of(delivered.first)).to include("This is a reminder")
    expect(flash[:alert]).to be_nil
    expect(flash[:alert_yellow]).to be_nil
  end

  it "declines an order that never named an account without a word about mail" do
    order = order_at(:staff_approval, price: 10)
    order.update_columns(user_id: nil)
    patch job_order_quote_path(order), params: { approved: "false", status_row_id: order.latest_status.id }
    expect(response).to redirect_to(job_order_path(order.id))
    expect(flash[:alert_yellow]).to be_nil
    expect(delivered).to be_empty
  end

  it "says it in French" do
    order = order_at(:user_approval, price: 10)
    owner.soft_delete!
    patch job_order_resend_quote_email_path(order, locale: "fr")
    expect(flash[:alert_yellow]).to eq("Aucun courriel n'a été envoyé : le compte du client a été supprimé.")
  end

  it "says nothing about mail when staff chose to send none" do
    order = order_at(:being_processed, price: 10)
    owner.soft_delete!
    patch job_order_processed_path(order), params: { completed: "true", send_email: "false" }
    expect(status_of(order)).to eq("Completed (Waiting for Payment)")
    expect(flash[:alert_yellow]).to be_nil
  end

  it "says nothing about a deleted account for an order that never named one" do
    order = order_at(:completed, price: 10)
    order.update_columns(user_id: nil)
    patch job_order_paid_path(order), params: { paid: "true" }
    expect(flash[:alert_yellow]).to be_nil
  end
end
