# frozen_string_literal: true

require "rails_helper"

# The wait a sign-in page adds to the refusal of a locked account.
RSpec.describe ApplicationHelper, "#page_lock_wait" do
  it "adds nothing without an account" do
    expect(helper.page_lock_wait(nil)).to eq("")
  end
end
