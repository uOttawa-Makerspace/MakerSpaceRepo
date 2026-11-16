# frozen_string_literal: true

require "rails_helper"

# Airbrake sends errors and route performance stats, but not per-query stats: those build a backtrace on every SQL
# event. The setting is named so it can be pinned here; the configure block that reads it only runs with
# credentials, and the test environment turns all stats off itself (config/environments/test.rb).
RSpec.describe "Airbrake query stats" do
  it "are turned off" do
    expect(Rails.application.config.x.airbrake_query_stats).to be(false)
  end
end
