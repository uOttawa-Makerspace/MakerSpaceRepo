# frozen_string_literal: true

require "rails_helper"

# The home page's own words come from the locale files, one language at a time.
RSpec.describe "Home page wording", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  before { block_external_http! }

  def home(locale)
    get root_path(locale: locale)
    expect(response).to have_http_status(:ok)
    Capybara.string(response.body)
  end

  def calendar_message(page) = page.find("#calendar", visible: :all).text(:all).squish

  it "words the shortcuts, the store and the empty opening hours in English" do
    page = home("en")

    expect(page).to have_css("#ShortcutButton", text: "Shortcuts", visible: :all)
    expect(page).to have_css("#shortcutsOffcanvasLabel", text: "Shortcuts", visible: :all)
    expect(page).to have_css("h2.d-inline", text: "MakerStore", exact_text: true)
    expect(page).to have_css("#storeCarousel .card-title", text: "MakerStore", exact_text: true)
    expect(calendar_message(page)).to eq("No open hours available")
  end

  it "words them in French" do
    page = home("fr")

    expect(page).to have_css("#ShortcutButton", text: "Raccourcis", visible: :all)
    expect(page).to have_css("#shortcutsOffcanvasLabel", text: "Raccourcis", visible: :all)
    expect(page).to have_css("h2.d-inline", text: "MakerStore", exact_text: true)
    expect(page).to have_css("#storeCarousel .card-title", text: "MakerStore", exact_text: true)
    expect(calendar_message(page)).to eq("Aucune heure d'ouverture disponible")
  end

  it "says on the hours page, too, that nothing is open, in the page's language only" do
    { "en" => "No open hours available", "fr" => "Aucune heure d'ouverture disponible" }.each do |locale, message|
      get hours_path(locale: locale)

      expect(calendar_message(Capybara.string(response.body))).to eq(message)
    end
  end

  describe "a workshop's date" do
    # A one-digit day and hour: English pads the day with a zero and the hour with a space.
    let(:start) { Time.zone.local(2026, 3, 5, 9, 5) }

    before do
      travel_to(Time.zone.local(2026, 3, 1, 12))
      event = { "name" => "Soldering", "startTime" => start.to_i * 1000 }
      stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/})
        .to_return(status: 200, body: { events: [event] }.to_json, headers: { "Content-Type" => "application/json" })
    end

    def card(locale) = home(locale).find(".workshop-card")

    def month_and_moment(locale)
      found = card(locale)
      [found.find(".workshop-date span").text(:all), found.find(".workshop-date-side").text(:all)]
    end

    it "reads in English" do
      expect(month_and_moment("en")).to eq(["Mar", "Thu, Mar 05,  9:05 AM"])
    end

    it "reads in French" do
      expect(month_and_moment("fr")).to eq(["mars", "jeu. 5 mars, 9\u00A0h\u00A005"])
    end

    it "shortens a French month with its full stop" do
      event = { "name" => "Soldering", "startTime" => Time.zone.local(2026, 12, 22, 14, 30).to_i * 1000 }
      stub_request(:get, %r{\Ahttps://simpli\.events/api/organizer/})
        .to_return(status: 200, body: { events: [event] }.to_json, headers: { "Content-Type" => "application/json" })

      expect(month_and_moment("fr")).to eq(["déc.", "mar. 22 déc., 14\u00A0h\u00A030"])
    end
  end

  describe "a member's skills and development tracks",
           mutant_expression: %w[StaticPagesController#skill_entries StaticPagesController#skill_entry
                                 StaticPagesController#track_progress_entries StaticPagesController#track_entry] do
    let(:member) { create(:user, :regular_user) }
    let(:laser) { create(:training, name_en: "Laser Cutting", name_fr: "Découpe laser") }
    let(:soldering) { create(:training, name_en: "Soldering", name_fr: "Soudure") }

    before do
      member.programs.create!(program_type: Program::DEV_PROGRAM)
      certify(laser, "Beginner")
      certify(soldering, "Advanced")
      modules = create_list(:learning_module, 3, training: laser)
      create(:learning_module_track, :completed, user: member, learning_module: modules.first)
      create(:learning_module_track, user: member, learning_module: create(:learning_module, training: soldering))
      log_in!(member)
    end

    def certify(training, level)
      session = create(:training_session, training: training, level: level)
      create(:certification, user: member, training_session: session, training: training)
    end

    def skills(locale)
      home(locale).all("#home-skills .row .col").map { |cell| cell.text.squish }.each_slice(2).to_a
    end

    def tracks(locale)
      home(locale).all(".volunteer-task-list li").map { |item| item.text.squish }
    end

    it "names them in English" do
      expect(skills("en")).to contain_exactly(["Laser Cutting", "Beginner"], ["Soldering", "Advanced"])
      expect(tracks("en")).to contain_exactly("Laser Cutting 1/3", "Soldering 0/1")
    end

    it "names them and their levels in French" do
      expect(skills("fr")).to contain_exactly(["Découpe laser", "Débutant"], ["Soudure", "Avancé"])
      expect(tracks("fr")).to contain_exactly("Découpe laser 1/3", "Soudure 0/1")
    end

    # Asked of the card's own reader: the badges card beside it cannot draw such a certification.
    it "leaves out a certification whose session or training is gone" do
      certify(create(:training), "Beginner").update_columns(training_session_id: nil)
      certify(create(:training), "Beginner").training_session.update_columns(training_id: nil)

      expect(StaticPagesController.new.send(:skill_entries, member).map(&:first))
        .to contain_exactly("Laser Cutting", "Soldering")
    end

    it "lists five of the member's own certifications at most" do
      certify(create(:training), "Beginner").update!(user: create(:user, :regular_user))
      4.times { certify(create(:training), "Beginner") }

      entries = StaticPagesController.new.send(:skill_entries, member)

      expect(entries.size).to eq(5)
      expect(Certification.where(user: member).count).to eq(6)
    end

    # Five for the two cards (skills, tracks with their modules and trainings, the module totals) and three for
    # the badges beside them, however many certifications and tracks there are.
    it "reads them in as many queries as before" do
      sqls = capture_queries { home("fr") }

      expect(sqls.grep(/certifications|trainings|training_sessions|learning_module/).size).to eq(8)
    end
  end
end
