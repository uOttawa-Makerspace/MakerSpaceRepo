# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerHoursHelper do
  it "describes the outcome of a reviewed volunteer hour in the current language" do
    expect([true, false].map { |approval| helper.return_approval(approval) }).to eq(["Approved", "Not Approved"])
    I18n.with_locale(:fr) do
      expect([true, false].map { |approval| helper.return_approval(approval) }).to eq(["Approuvée", "Non approuvée"])
    end
  end
end
