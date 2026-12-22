# frozen_string_literal: true

require "rails_helper"

# The search box of the hours per user page, in a real browser.
RSpec.describe "Volunteer hours per user search", type: :system do
  let(:task) { create(:volunteer_task, title: "Open house set up") }

  before do
    ["Alex Example", "Sam Sample"].each do |name|
      member = create(:user, :volunteer_with_volunteer_program, name: name)
      create(:volunteer_hour, user: member, volunteer_task: task, approval: true)
    end
    log_in_as(create(:user, :staff), to: volunteer_hour_per_user_volunteer_hours_path)
  end

  def open_details_of(name)
    find("tr[data-bs-toggle='collapse']", text: name).click
  end

  it "still opens a member's hours after the box was typed in and cleared" do
    fill_in "query", with: "alex"
    fill_in "query", with: ""
    open_details_of("Alex Example")

    expect(page).to have_css("tr.collapse.show td", text: "Open house set up")
  end

  it "lists the members whose name holds the text, with their hours to open, and everyone once cleared" do
    fill_in "query", with: "sam"
    click_on "Search"

    expect(page).to have_css("td.username", count: 1, text: "Sam Sample")
    open_details_of("Sam Sample")
    expect(page).to have_css("tr.collapse.show td", text: "Open house set up")

    fill_in "query", with: ""
    click_on "Search"
    expect(page).to have_css("td.username", count: 2)
  end

  it "keeps an opened member's rows inside the screen of a phone, with the link to correct them in reach" do
    task.update!(title: "Openhousepreparationmeeting")
    Capybara.reset_sessions!
    log_in_as(create(:user, :admin), to: volunteer_hour_per_user_volunteer_hours_path)

    on_phone do
      open_details_of("Sam Sample")
      expect(page).to have_css("tr.collapse.show")
      wait_for_page_settled
      expect(crossing_elements).to eq([])
      click_on "Correct hours"
      expect(page).to have_css("h1", text: "Correct volunteer hours")
      expect(crossing_elements).to eq([])
    end
  end
end
