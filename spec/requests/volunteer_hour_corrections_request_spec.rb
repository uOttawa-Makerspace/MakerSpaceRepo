# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Volunteer hour corrections (HTTP contract)", type: :request,
  mutant_expression: "VolunteerHours::CorrectionsController*" do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :volunteer_with_volunteer_program, name: "Alex Example") }
  let(:task) { create(:volunteer_task, title: "booth", cc: 8, hours: 3) }
  let!(:hour) do
    create(:volunteer_hour, user: member, volunteer_task: task, total_time: 3, approval: true,
      date_of_task: Date.new(2026, 3, 9))
  end

  def open_form = get(new_volunteer_hour_correction_path(hour))

  def send_correction(hours, seen: "3.0")
    post volunteer_hour_correction_path(hour), params: {hours: hours, seen: seen}
  end

  def page = Nokogiri::HTML(response.body)

  describe "who may" do
    it "sends a guest to sign in from both addresses, changing nothing" do
      open_form
      expect(response).to redirect_to(login_path(back_to: new_volunteer_hour_correction_path(hour)))
      send_correction("1")
      expect(response).to redirect_to(login_path)
      expect(hour.reload.total_time).to eq(3)
    end

    %i[staff volunteer regular_user].each do |role|
      it "refuses a #{role} on both addresses, changing nothing" do
        user = role == :volunteer ? create(:user, :volunteer_with_volunteer_program) : create(:user, role)
        vol_login!(user)

        [-> { open_form }, -> { send_correction("1") }].each do |request|
          request.call
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
        end
        expect(hour.reload.total_time).to eq(3)
        expect(AdminChange.count).to eq(0)
      end
    end

    it "refuses an admin's own hours and rows that are not approved" do
      vol_login!(admin)
      [{user: admin}, {user: member, approval: false}, {approval: nil}].each do |attributes|
        hour.update!(attributes)
        send_correction("1")
        expect(response).to redirect_to(root_path)
        expect(hour.reload.total_time).to eq(3)
      end
    end

    it "answers not found for a row that does not exist" do
      vol_login!(admin)
      get new_volunteer_hour_correction_path(0)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "for an admin" do
    before { vol_login!(admin) }

    it "shows the member, task, date and stored hours, the number field and the sentence about CC" do
      open_form

      expect(response).to have_http_status(:ok)
      expect(page.css("dd").map { |dd| dd.text.squish }).to eq(["Alex Example", "booth", "Mar 09, 2026", "3.0"])
      expect(page.at_css("input#hours")).to have_attributes(name: "input")
      expect(page.at_css("input#hours").to_h).to include("type" => "number", "value" => "3.0", "min" => "0",
        "max" => "999.99", "step" => "0.01")
      expect(page.at_css("input#seen")["value"]).to eq("3.0")
      expect(response.body).to include("the CC awarded for this task stays as it is")
    end

    it "leaves the CC sentence out for a task that awards none" do
      task.update!(cc: 0)
      open_form
      expect(response.body).not_to include("CC awarded")
    end

    it "is in French" do
      get new_volunteer_hour_correction_path(hour, locale: "fr")
      expect(page.at_css("h1").text.squish).to eq("Corriger des heures de bénévolat")
      expect(page.css("dt").map { |dt| dt.text.squish }).to eq(["Membre", "Tâche", "Date", "Heures enregistrées"])
    end

    it "names the task in the language of the page, on the form and in the message" do
      task.update!(title_fr: "kiosque")
      get new_volunteer_hour_correction_path(hour, locale: "fr")
      expect(page.css("dd")[1].text.squish).to eq("kiosque")

      post volunteer_hour_correction_path(hour, locale: "fr"), params: {hours: "2", seen: "3.0"}
      expect(flash[:notice]).to eq("Les heures de Alex Example pour kiosque sont maintenant de 2.0.")
    end

    it "leads back to the member on the hours per user page" do
      open_form
      back = volunteer_hour_per_user_volunteer_hours_path(query: member.username)
      expect(page.css(".breadcrumb a").map { |link| link["href"] }).to eq([volunteers_path, back])
      expect(page.css("form + a, form a").map { |link| link["href"] }).to eq([back])
    end

    it "saves the hours, goes back to the member and says the new value" do
      send_correction("1.25")

      expect(response).to redirect_to(volunteer_hour_per_user_volunteer_hours_path(query: member.username))
      expect(flash[:notice]).to eq("The hours of Alex Example for booth are now 1.25.")
      expect(hour.reload.total_time).to eq(1.25)
      follow_redirect!
      expect(page.at_css("td.username + td b").text.squish).to eq("1.25")
      expect(AdminChange.sole)
        .to have_attributes(action: "volunteer_hours_corrected", actor: admin, subject: member)
    end

    it "shows the task's title in the message as it was typed" do
      task.update!(title: "Booth <b>R&D</b>")
      send_correction("2")
      follow_redirect!
      expect(page.at_css(".alert-success").text.squish).to include("for Booth <b>R&D</b> are now 2.0.")
    end

    it "says nothing changed for the value already stored, and records nothing" do
      send_correction("3")
      expect(flash[:notice]).to eq("The hours of Alex Example for booth were already 3.0; nothing changed.")
      expect(AdminChange.count).to eq(0)
    end

    it "refuses a bad value with a message and keeps what was typed" do
      ["abc", "-2", "1000", "1.234", ""].each do |typed|
        send_correction(typed)
        expect(response).to have_http_status(:unprocessable_content)
        message = page.at_css(".alert-danger[role=alert]").text.squish
        expect(message).to start_with("Enter a number of hours from 0 to 999.99")
        expect(page.at_css("input#hours")["value"]).to eq(typed)
      end
      expect(hour.reload.total_time).to eq(3)
      expect(AdminChange.count).to eq(0)
    end

    it "refuses a form that sends no hours, or a list of them, like a bad value" do
      [{seen: "3.0"}, {hours: ["2"], seen: "3.0"}].each do |params|
        post volunteer_hour_correction_path(hour), params: params
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css(".alert-danger[role=alert]").text.squish).to start_with("Enter a number of hours")
      end
      expect(hour.reload.total_time).to eq(3)
      expect(AdminChange.count).to eq(0)
    end

    it "refuses a second admin's older form with the current value, and accepts it when sent again" do
      send_correction("2", seen: "3.0")
      send_correction("5", seen: "3.0")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css(".alert-danger[role=alert]").text.squish).to include("They are now 2.0.")
      expect(page.at_css("input#seen")["value"]).to eq("2.0")
      expect(page.at_css("input#hours")["value"]).to eq("5")
      expect(page.at_css("[data-stored-hours]").text.squish).to eq("2.0")
      expect(hour.reload.total_time).to eq(2)

      send_correction("5", seen: "2.0")
      expect(hour.reload.total_time).to eq(5)
      expect(AdminChange.count).to eq(2)
    end

    it "tells an older form about the other correction first, also when what was typed is not a number of hours" do
      send_correction("5", seen: "3.0")
      send_correction("1.234", seen: "3.0")

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css(".alert-danger[role=alert]").text.squish).to include("They are now 5.0.")
      expect(page.at_css("input#seen")["value"]).to eq("5.0")
    end

    it "shows the change in the change history" do
      send_correction("2")
      get admin_admin_changes_path(kind: "volunteer_hours_corrected")
      expect(page.css("tbody tr").sole.text.squish)
        .to include("Alex Example", "Volunteer hours for booth corrected from 3.0 to 2.0")
    end
  end

  describe "what follows a correction" do
    before do
      create(:volunteer_hour, user: member, volunteer_task: task, total_time: 4, approval: true)
      vol_login!(admin)
      send_correction("1.5")
    end

    it "shows in the member's My Stats total" do
      vol_login!(member)
      get my_stats_volunteers_path
      expect(page.css(".card").map { |card| card.text.squish }).to include("Hours Logged: 5.5")
    end

    it "shows in the transcript's total" do
      vol_login!(member)
      get transcript_volunteers_path
      expect(page.css(".fs-3.text-primary").map { |total| total.text.squish }).to include("5.5")
    end

    # The approved request the first row was written for: its award carries the time the request was made.
    def paid_request
      create(:volunteer_task_request, :approved, user: member, volunteer_task: task).tap do |request|
        hour.update_columns(date_of_task: request.created_at)
      end
    end

    def task_line = page.css("tbody tr").map { |row| row.text.squish }.grep(/booth/i).sole

    it "shows on the task's line of the transcript and of My Stats" do
      paid_request
      vol_login!(member)

      get transcript_volunteers_path
      expect(task_line).to end_with("1.5 hrs")
      get my_stats_volunteers_path
      expect(task_line).to end_with("1.5 hrs")
    end

    it "shows on the task's line and in the total of My Tasks" do
      paid_request
      vol_login!(member)

      get my_tasks_volunteer_tasks_path
      expect(task_line).to include("1.5 hrs")
      expect(page.text.squish).to match(/#{I18n.t("volunteer_area.tasks.mine.total_hours")}:? 1\.5/)
    end

    it "shows in the list of processed requests" do
      paid_request
      get volunteer_task_requests_path(tab: "processed")
      expect(task_line).to include("1.5 hrs")
    end

    it "shows in the hours per user page's totals" do
      get volunteer_hour_per_user_volunteer_hours_path
      expect(page.css("h5").last.text.squish).to include("5.5 hours")
      expect(page.at_css("td.username + td b").text.squish).to eq("5.5")
    end
  end

  describe "the link on the hours per user page" do
    def links
      get volunteer_hour_per_user_volunteer_hours_path
      page.css("a").map { |a| a["href"] }.grep(%r{/correction/new})
    end

    it "is there for an admin on approved rows of others only" do
      create(:volunteer_hour, user: member, volunteer_task: task, total_time: 1, approval: false)
      Program.create!(user: admin, program_type: Program::VOLUNTEER, active: true)
      create(:volunteer_hour, user: admin, volunteer_task: task, total_time: 1, approval: true)
      vol_login!(admin)
      expect(links).to eq([new_volunteer_hour_correction_path(hour)])
    end

    it "is not there for staff" do
      vol_login!(create(:user, :staff))
      expect(links).to be_empty
    end
  end
end
