# frozen_string_literal: true

require "rails_helper"

# A message the server refuses stays in the chat field, and the page says why.
RSpec.describe "Job order chat, refused message", type: :system do
  it "keeps the typed text and shows the reason when the message is refused" do
    seed_job_statuses!
    owner = create(:user, :regular_user)
    order = make_job_order!(owner: owner, status_key: :staff_approval)

    log_in_as(owner, to: job_order_path(order))
    fill_in "chat_message[message]", with: "   "
    click_button "Send"

    within("#flash") { expect(page).to have_content("Failed to send message") }
    expect(page).to have_field("chat_message[message]", with: "   ")
    expect(page).to have_button("Send", disabled: false)
    expect(ChatMessage.where(job_order: order).count).to eq(0)
  end

  it "clears the field when the message is sent" do
    seed_job_statuses!
    owner = create(:user, :regular_user)
    order = make_job_order!(owner: owner, status_key: :staff_approval)

    log_in_as(owner, to: job_order_path(order))
    fill_in "chat_message[message]", with: "Is it ready?"
    click_button "Send"

    within("#chat-messages") { expect(page).to have_content("Is it ready?") }
    expect(page).to have_field("chat_message[message]", with: "")
    expect(page).to have_no_css("#flash .alert")
  end
end
