# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerContactedSwitchComponent, type: :component do
  def render_switch(contacted:)
    rental = build_stubbed(:locker_rental, :active, contacted_for_clearance: contacted)
    render_inline(described_class.new(rental: rental, label: "Contacted, locker 12"))
    rental
  end

  it "has no id, as a rental can be in two tables, and is not restored by the browser on a reload" do
    render_switch(contacted: false)

    expect(page).to have_css("input[type='checkbox'][autocomplete='off']:not([id])")
  end

  it "sends the state of the box to the rental, a 0 when it is not ticked" do
    rental = render_switch(contacted: false)

    action = "/locker_rentals/#{rental.id}/toggle_contacted"
    box = "input[type='checkbox'][name='contacted'][value='1']"
    expect(page).to have_css("form[action='#{action}'] input[name='_method'][value='patch']", visible: :all)
    expect(page).to have_css("form input[type='hidden'][name='contacted'][value='0'] + #{box}", visible: :all)
    expect(page).to have_css("#{box}:not([checked])")
  end

  it "shows a stored mark as a ticked switch with its label, sent as soon as it changes" do
    render_switch(contacted: true)

    switch = ".form-check.form-switch input.form-check-input"
    expect(page).to have_css("#{switch}[checked][aria-label='Contacted, locker 12']")
    expect(page).to have_css("input[type='checkbox'][onchange='this.form.requestSubmit()']")
  end
end
