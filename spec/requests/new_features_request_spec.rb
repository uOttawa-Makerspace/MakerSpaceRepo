# frozen_string_literal: true

require "rails_helper"

# "New features" of the admin area: who has the new look of the admin calendar, switching one person
# (PATCH /admin/new_features/:look/people/:id) and deciding for everyone (PATCH /admin/new_features/:look).
RSpec.describe "New features of the admin area", type: :request,
                                                 mutant_expression: ["Admin::NewFeaturesController*",
                                                                     "Admin::NewFeatures::PeopleController*",
                                                                     "LookChoosing*"] do
  let(:password) { "asa32A353#" }
  let(:admin) { create(:user, :admin, name: "Ada Admin") }
  let!(:other) { create(:user, :admin, name: "Bruno Brownlee") }
  let(:look) { NewLook.new(:calendar) }

  def log_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
    expect(response).to redirect_to(root_path)
  end

  def rows = Setting.where("key LIKE 'new_look/%'").order(:key).pluck(:key, :value)

  def page_html = Nokogiri::HTML(response.body)

  def person(user) = page_html.at_css("tr[data-person='#{user.id}']")

  def switch_of(user) = person(user).at_css("input[type='checkbox']")

  def names = page_html.css("tr[data-person] th").map { |cell| cell.children.first.text.strip }

  def switch(user, on, **options)
    patch admin_new_feature_person_path("calendar", user.id), params: { on: on }, **options
  end

  def decide(state, **extra) = patch(admin_new_feature_path("calendar"), params: { state: state, **extra })

  describe "for an admin" do
    before { log_in(admin) }

    it "is linked from the General menu" do
      get admin_new_features_path

      expect(page_html.at_css("a.dropdown-item[href='#{admin_new_features_path}']").text).to eq("New features")
    end

    it "says who uses the new calendar, by when to decide, and what people choosing means" do
      travel_to(Time.zone.local(2027, 3, 9, 12)) { look.choose(other, true) }

      get admin_new_features_path

      expect(response.body).to include("New calendar", "Decide by February 28", "1 of 2 admins uses it now.",
                                       "Everyone starts with the old calendar and can switch on the calendar page.")
      expect(person(other).text.squish).to include("Bruno Brownlee", "New", "March 9")
      expect(person(admin).text.squish).to include("Ada Admin", "Old", "Never switched")
      expect(switch_of(other)["checked"]).to eq("checked")
      expect(switch_of(other)["role"]).to eq("switch")
      expect(switch_of(other)["aria-label"]).to eq("New calendar for Bruno Brownlee")
      expect(switch_of(admin)["checked"]).to be_nil
      expect(page_html.at_css("button[value='choose']")["aria-pressed"]).to eq("true")
      expect(page_html.at_css("button[value='off']")["aria-pressed"]).to eq("false")
    end

    it "words the page in French" do
      get admin_new_features_path(locale: "fr")

      expect(response.body).to include("Nouveautés", "Nouveau calendrier", "Décider d’ici le 28 février",
                                       "Au choix de chacun", "N’a jamais changé")
    end

    it "finds a person by name, and lists only who uses the new one" do
      look.choose(other, true)

      get admin_new_features_path(q: "brown")
      expect(names).to eq(["Bruno Brownlee"])

      get admin_new_features_path(q: "nobody by this name")
      expect(names).to eq([])
      expect(response.body).to include("Nobody matches.")

      get admin_new_features_path(show: "new")
      expect(names).to eq(["Bruno Brownlee"])
      expect(response.body).to include("All 2", "Uses the new one 1")

      get admin_new_features_path(q: "ada", show: "new")
      expect(names).to eq([])
    end

    it "counts in the filter those the search finds, and in the sentence everybody" do
      look.choose(other, true)

      get admin_new_features_path(q: "ada")

      expect(response.body).to include("All 1", "Uses the new one 0", "1 of 2 admins uses it now.")
    end

    it "reads the search as text, without NUL bytes, and takes a list or a hash for no search" do
      get admin_new_features_path(q: "bro\u0000wn")
      expect(names).to eq(["Bruno Brownlee"])
      expect(page_html.at_css("input[name='q']")["value"]).to eq("brown")

      [{ a: "1" }, ["brown"]].each do |search|
        get admin_new_features_path(q: search)

        expect(response).to have_http_status(:ok), search.inspect
        expect(names).to contain_exactly("Ada Admin", "Bruno Brownlee")
        expect(page_html.at_css("input[name='q']")["value"]).to eq("")
      end
    end

    it "puts the focus back on the switch just used, and only then" do
      switch(other, "1", headers: { "HTTP_REFERER" => admin_new_features_url })
      follow_redirect!

      expect(switch_of(other)["autofocus"]).to be_present
      expect(switch_of(admin)["autofocus"]).to be_nil

      get admin_new_features_path
      expect(switch_of(other)["autofocus"]).to be_nil
    end

    it "puts no focus on the safe answer of an open question when somebody was just switched" do
      asked = admin_new_features_url(ask: "calendar")
      keep = "a[href='#{admin_new_features_path}']:contains('Keep it')"

      get asked
      expect(page_html.at_css(keep)["autofocus"]).to be_present

      switch(other, "1", headers: { "HTTP_REFERER" => asked })
      expect(response).to redirect_to(asked)
      follow_redirect!

      html = page_html
      expect(html.css("[autofocus]").to_a).to eq([html.at_css("tr[data-person='#{other.id}'] input[type='checkbox']")])
      expect(html.at_css(keep)).to be_present
    end

    it "puts the focus on the state in force after a decision for everyone, and only then" do
      NewLook::STATES.each do |state|
        decide(state, confirmed: "1")
        follow_redirect!

        expect(page_html.css("[autofocus]").map { |element| element["value"] }).to eq([state])
        expect(page_html.at_css("button[value='#{state}']")["aria-pressed"]).to eq("true")
      end

      get admin_new_features_path
      expect(page_html.css("[autofocus]")).to be_empty

      look.everyone = "choose"
      decide("off")
      follow_redirect!
      expect(page_html.css("[autofocus]").map { |element| element.text.strip }).to eq(["Keep it"])
    end

    it "marks the person just switched for the list, only when the choice was taken" do
      # the second time stores nothing new, and is still the person just switched
      2.times do
        switch(other, "1")
        expect(flash[:switched]).to eq(other.id)
        follow_redirect!
      end

      look.everyone = "off"
      switch(other, "1")
      expect(flash[:switched]).to be_nil
    end

    it "answers 400 to anything but 1 or 0 for a person, and stores nothing" do
      look.choose(other, true)
      stored = rows

      ["true", "yes", "2", "", ["1"], { a: "1" }].each do |on|
        switch(other, on)

        expect(response).to have_http_status(:bad_request), on.inspect
      end
      expect(rows).to eq(stored)

      patch admin_new_feature_person_path("calendar", other.id)
      expect(response).to redirect_to(root_path)
      expect(rows).to eq(stored)
    end

    it "switches no locked or deactivated admin" do
      locked = create(:user, :admin)
      gone = create(:user, :admin)
      locked.lock_account!
      User.where(id: gone.id).update_all(deactivated_at: Time.current)

      [locked, gone].each do |user|
        switch(user, "1")

        expect(response).to have_http_status(:not_found)
      end
      expect(rows).to be_empty
    end

    it "switches another person, however often it is sent, and goes back to the list as it was" do
      2.times { switch(other, "1", headers: { "HTTP_REFERER" => admin_new_features_url(q: "bru") }) }

      expect(response).to redirect_to(admin_new_features_url(q: "bru"))
      expect(response).to have_http_status(:see_other)
      expect(rows).to eq([["new_look/calendar/user/#{other.id}", "on"]])
      expect(look.on_for?(admin)).to be(false)

      switch(other, "0")

      expect(response).to redirect_to(admin_new_features_path)
      expect(look.on_for?(other)).to be(false)
    end

    it "switches nobody who cannot open the calendar, and keeps what they had chosen" do
      staff = create(:user, :staff)
      former = create(:user, :admin)
      gone = create(:user, :admin)
      [former, gone].each { |user| look.choose(user, true) }
      former.update_columns(role: "staff")
      gone.update_columns(deleted: true)
      stored = rows

      [staff, former, gone].each do |user|
        switch(user, "0")
        expect(response).to have_http_status(:not_found), user.role
      end
      expect(rows).to eq(stored)

      get admin_new_features_path
      expect([staff, former, gone].filter_map { |user| person(user) }).to eq([])
    end

    it "asks before it turns the look off for everyone, and changes nothing until then" do
      look.choose(other, true)

      decide("off")

      expect(response).to redirect_to(admin_new_features_path(ask: "calendar"))
      expect(response).to have_http_status(:see_other)
      expect(look.everyone).to eq("choose")
      follow_redirect!
      expect(response.body).to include("Turn the new calendar off for everyone?",
                                       "1 person goes back to the old calendar the next time they open it. " \
                                       "No event changes. If you allow it again later, their choice comes back.")
      keep = page_html.at_css("a[href='#{admin_new_features_path}']:contains('Keep it')")
      confirm = page_html.at_css("button:contains('Turn it off')")
      consequences = page_html.at_css("#ask-calendar-body").text
      expect(consequences).to include("1 person goes back")
      expect([keep, confirm].map { |answer| answer["aria-describedby"] }).to eq(["ask-calendar-body"] * 2)
    end

    it "turns it off once confirmed, shows the switches without letting them move, and keeps the choices" do
      look.choose(other, true)

      2.times { decide("off", confirmed: "1") }

      expect(response).to redirect_to(admin_new_features_path)
      expect(response).to have_http_status(:see_other)
      expect(look.everyone).to eq("off")
      follow_redirect!
      expect(response.body).to include("Everyone has the old calendar. What each person chose is kept.",
                                       "0 of 2 admins use it now.", "so you cannot switch one person at a time.")
      expect(switch_of(other)["disabled"]).to eq("disabled")
      expect(switch_of(other)["aria-describedby"]).to eq("look-calendar-locked")
      expect(rows).to include(["new_look/calendar/user/#{other.id}", "on"])

      decide("choose")

      expect(look.on_for?(other)).to be(true)
    end

    it "turns it on for everyone without a question, and refuses a single switch until people choose again" do
      decide("on")

      expect(look.everyone).to eq("on")
      stored = rows
      follow_redirect!
      expect(response.body).to include("Everyone has the new calendar. What each person chose is kept.")

      switch(other, "1")
      follow_redirect!

      reason = "An admin has decided this for everyone, so there is nothing to choose. Nothing was changed."
      expect(response.body.scan(reason).size).to eq(1)
      expect(rows).to eq(stored)
    end

    it "asks again for an empty confirmation, and not at all about a look that is off already" do
      decide("off", confirmed: "")
      expect(response).to redirect_to(admin_new_features_path(ask: "calendar"))

      look.everyone = "off"
      decide("off")

      expect(response).to redirect_to(admin_new_features_path)
    end

    it "asks only when the address names this look, and lists everybody unless the new one alone is asked for" do
      look.choose(other, true)

      [{}, { ask: "kiosk" }, { show: "all" }].each do |query|
        get admin_new_features_path(query)

        expect(response.body).not_to include("Turn the new calendar off for everyone?"), query.inspect
        expect(names).to contain_exactly("Ada Admin", "Bruno Brownlee")
      end
    end

    it "asks nothing about a look that is off already" do
      look.everyone = "off"

      get admin_new_features_path(ask: "calendar")

      expect(response.body).not_to include("Turn the new calendar off for everyone?")
    end

    it "refuses an unknown state, look or person" do
      decide("maybe")
      expect(response).to have_http_status(:bad_request)

      patch admin_new_feature_path("kiosk"), params: { state: "on" }
      expect(response).to have_http_status(:not_found)

      patch admin_new_feature_person_path("kiosk", other.id), params: { on: "1" }
      expect(response).to have_http_status(:not_found)

      patch admin_new_feature_person_path("calendar", 0), params: { on: "1" }
      expect(response).to have_http_status(:not_found)

      patch admin_new_feature_path("calendar")
      expect(response).to redirect_to(root_path)
      expect(rows).to be_empty
    end

    it "saves nothing while previewing the site as another role" do
      post role_preview_path, params: { role: "staff" }

      switch(other, "1")
      decide("on")

      expect(flash[:alert]).to include("Exit the preview to make changes.")
      expect(rows).to be_empty
      get admin_new_features_path
      expect(response).to redirect_to(root_path)
    end
  end

  %i[staff regular_user].each do |role|
    it "refuses a #{role} the page and both changes" do
      log_in(create(:user, role))

      get admin_new_features_path
      expect(response).to redirect_to(root_path)
      switch(other, "1")
      expect(response).to redirect_to(root_path)
      decide("on")
      expect(response).to redirect_to(root_path)
      expect(rows).to be_empty
    end
  end

  it "sends a guest to sign in for the page and both changes" do
    get admin_new_features_path
    expect(response.location).to include(login_path)
    switch(other, "1")
    expect(response.location).to include(login_path)
    decide("on")
    expect(response.location).to include(login_path)
    expect(rows).to be_empty
  end
end
