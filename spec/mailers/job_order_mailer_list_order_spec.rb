# frozen_string_literal: true

require "rails_helper"

# The quote mail keeps one order after a row moves (see StoredRowOrder#move_to_end).
RSpec.describe JobOrderMailer, type: :mailer do
  include JobOrderSpecHelpers

  before do
    seed_job_statuses!
    ActionMailer::Base.deliveries.clear
  end

  it "lists the tasks and the line items in the order they were added, in both languages" do
    order = make_job_order!(owner: create(:user, :regular_user), status_key: :user_approval)
    names = %w[Bravo Charlie Alpha]
    tasks = names.map { |name| order.job_tasks.create!(title: "Task #{name}") }
    items = names.map { |name| order.job_quote_line_items.create!(description: "Item #{name}", price: 1) }
    [tasks.first, items.first].each { |row| move_to_end(row) }

    described_class.send_job_quote(order.id).deliver_now

    mail = ActionMailer::Base.deliveries.last
    text = Nokogiri::HTML((mail.html_part || mail).body.decoded).text
    expect(text.scan(/Task (Bravo|Charlie|Alpha)/).flatten).to eq(names * 2)
    expect(text.scan(/Item (Bravo|Charlie|Alpha)/).flatten).to eq(names * 2)
  end
end
