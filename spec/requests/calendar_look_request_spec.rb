# frozen_string_literal: true

require "rails_helper"

# The line on the admin calendar that turns its new look on or off for the person (PATCH /admin/calendar/look).
RSpec.describe "Choosing the look of the admin calendar", type: :request,
                                                        mutant_expression: ["Admin::Calendar::LooksController*",
                                                        "LookChoosing*"] do
  let(:password) { "asa32A353#" }
  let(:space) { create(:space) }
  let(:admin) do
    create(:user, :admin, space_id: space.id).tap { |user| create(:staff_space, user: user, space: space) }
  end
  let(:look) { NewLook.new(:calendar) }
  let(:here) { "/admin/calendar?view=timeGridWeek&date=2027-03-16&hidden_events=Shift" }
  let(:decided) { "An admin has decided this for everyone, so there is nothing to choose. Nothing was changed." }

  def log_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
  end

  def rows = Setting.where("key LIKE 'new_look/%'").order(:key).pluck(:key, :value)

  def own_row = ["new_look/calendar/user/#{admin.id}", "on"]

  def choose(on, return_to: here)
    patch admin_calendar_look_path, params: { on: on, return_to: return_to }
  end

  def line
    Nokogiri::HTML(response.body).at_css("[data-new-look-line]")
  end

  def refusal
    Nokogiri::HTML(response.body).css("[data-new-look-refused]")
  end

  describe "for an admin" do
    before { log_in(admin) }

    it "offers the new calendar on the old page, to be sent back to the address shown" do
      get here

      expect(line.text.squish).to include("There is a new calendar.", "Try it now; you can come back at any time.",
                                          "What is different?", "Try the new calendar")
      expect(line.text).not_to include("This browser is too old")
      form = line.at_css("form[action='#{admin_calendar_look_path}']")
      expect(form.at_css("input[name='return_to']")["value"]).to eq(here)
      expect(form.at_css("input[name='on']")["value"]).to eq("1")
    end

    it "says until when the old one stays, and offers it, on the new page" do
      look.choose(admin, true)

      get admin_calendar_index_path

      expect(line.text.squish).to include("You are using the new calendar.", "The old one stays until February 28.",
                                          "Back to the old calendar")
      expect(line.at_css("input[name='on']")["value"]).to eq("0")
    end

    it "says that the differences are those of the week view, and is not printed" do
      get admin_calendar_index_path

      expect(line.at_css(".new-look-difference").text.squish).to include("In the week view: A number shows")
      expect(line["class"].split).to include("d-print-none")

      get admin_calendar_index_path(locale: "fr")

      expect(line.at_css(".new-look-difference").text.squish).to include("Dans la vue de la semaine :")
    end

    it "holds the sentence for a browser that cannot show the new calendar" do
      look.choose(admin, true)

      get admin_calendar_index_path

      expect(line.at_css(".new-look-too-old").text)
        .to eq("This browser is too old for the new calendar, so you see the old one.")
    end

    it "words the line in French" do
      look.choose(admin, true)

      get admin_calendar_index_path(locale: "fr")

      expect(line.text.squish).to include("Vous utilisez le nouveau calendrier.", "L’ancien reste jusqu’au 28 février.",
                                          "Quoi de différent?", "Revenir à l’ancien calendrier")
    end

    it "turns the new look on and returns to the same week, view and filters, however often it is sent" do
      2.times { choose("1") }

      expect(response).to redirect_to(here)
      expect(response).to have_http_status(:see_other)
      expect(rows).to eq([own_row])
      follow_redirect!
      expect(line.text.squish).to include("You are using the new calendar.")
    end

    it "turns it off again" do
      look.choose(admin, true)

      choose("0")

      expect(response).to redirect_to(here)
      expect(look.on_for?(admin)).to be(false)
    end

    it "follows no address off this site" do
      ["https://elsewhere.example/admin/calendar", "//elsewhere.example", "/\\elsewhere.example",
       "javascript:alert(1)", ""].each do |address|
        choose("1", return_to: address)

        expect(response).to redirect_to(admin_calendar_index_path), address
      end
    end

    it "changes nothing without saying which way" do
      patch admin_calendar_look_path, params: { return_to: here }

      expect(response).to redirect_to(root_path)
      expect(rows).to be_empty
    end

    it "answers 400 to anything but 1 or 0, and stores nothing" do
      look.choose(admin, true)
      stored = rows

      ["true", "yes", "2", "", ["1"], { a: "1" }].each do |on|
        choose(on)

        expect(response).to have_http_status(:bad_request), on.inspect
      end
      expect(rows).to eq(stored)
    end

    %w[on off].each do |state|
      it "shows no line while the look is #{state} for everyone, and refuses a choice sent anyway" do
        look.choose(admin, true)
        look.everyone = state
        stored = rows

        get admin_calendar_index_path
        expect(line).to be_nil
        expect(response.body).not_to include(admin_calendar_look_path)

        choose("0")

        expect(response).to redirect_to(here)
        expect(rows).to eq(stored)
        follow_redirect!
        expect(refusal.map { |message| message.text.strip }).to eq([decided])
        focused = Nokogiri::HTML(response.body).css("[autofocus]")
        expect(focused.map { |element| element.css("[data-new-look-refused]").size }).to eq([1])
        expect(response.body.scan(decided).size).to eq(1)

        get admin_calendar_index_path
        expect(refusal).to be_empty
      end
    end

    it "saves nothing while previewing the site as another role" do
      %w[staff regular_user].each do |role|
        post role_preview_path, params: { role: role }

        choose("1")

        expect(flash[:alert]).to include("Exit the preview to make changes.")
        expect(rows).to be_empty
        get admin_calendar_index_path
        expect(response).to redirect_to(root_path)
        delete role_preview_path
      end
    end
  end

  it "shows no line to an admin without a space, who has no calendar on the page" do
    log_in(create(:user, :admin))

    get admin_calendar_index_path

    expect(response.body).to include("You are not assigned to any spaces.")
    expect(line).to be_nil
  end

  %i[staff regular_user].each do |role|
    it "refuses a #{role} and stores nothing" do
      log_in(create(:user, role))

      choose("1")

      expect(response).to redirect_to(root_path)
      expect(rows).to be_empty
    end
  end

  it "sends a guest to sign in and stores nothing" do
    choose("1")

    expect(response.location).to include(login_path)
    expect(rows).to be_empty
  end
end
