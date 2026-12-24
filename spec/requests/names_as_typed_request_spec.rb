# frozen_string_literal: true

require "rails_helper"

# A person's name is shown as they typed it: no page or mail changes its capitals, hyphens or apostrophes.
RSpec.describe "Names are shown as typed", :aggregate_failures, type: :request do
  include ActiveJob::TestHelper

  typed = "Jean-Luc O'Neil-McDonald"

  let(:person) { create(:user, :admin, name: typed, username: "jeanluc") }
  let(:viewer) { create(:user, :admin, name: "Vera Viewer") }
  let(:space) { create(:space) }
  let(:task) { create(:volunteer_task, space: space) }

  # The text of each element the selector finds on the page.
  def shown(path, selector)
    get path
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).css(selector).map { |element| element.text.squish }
  end

  def announcement = create(:announcement, "volunteer", user: person)

  def join(user_type)
    create(:volunteer_task_join, :active, volunteer_task: task, user: person, user_type: user_type)
  end

  def task_request(approval) = create(:volunteer_task_request, user: person, volunteer_task: task, approval: approval)

  profile_link = "a.fw-bold[href='/jeanluc']"
  pages = {
    "the announcements" => ["td.username", -> { announcement && announcements_path }],
    "an announcement" => ["span.username, a.username", -> { announcement_path(announcement) }],
    "the admin announcements" => ["td.username", -> { announcement && admin_announcements_path }],
    "an admin announcement" => ["a.username", -> { admin_announcement_path(announcement) }],
    "the demoted certifications" => ["td.username", lambda do
      create(:certification, user: person).deactivate(viewer, "Unsafe")
      demotions_admin_certifications_path
    end],
    "the questions" => ["td.username", lambda do
      training = create(:training, spaces: [create(:space)])
      viewer.update!(space: training.spaces.first)
      create(:question, user: person, trainings: [training])
      questions_path
    end],
    "the volunteer hours per user" => ["td.username", lambda do
      Program.join(person, Program::VOLUNTEER)
      create(:volunteer_hour, user: person, volunteer_task: task, approval: true, total_time: 1)
      volunteer_hour_per_user_volunteer_hours_path
    end],
    "the volunteer list" => ["#active-volunteers a.fw-bold", lambda do
      Program.join(person, Program::VOLUNTEER)
      volunteer_list_volunteers_path
    end],
    "the inactive volunteers" => ["#inactive-volunteers a.fw-bold", lambda do
      Program.create!(user_id: person.id, program_type: Program::VOLUNTEER, active: false)
      volunteer_list_volunteers_path
    end],
    "the pending task requests" => [profile_link, -> { task_request(nil) && volunteer_task_requests_path }],
    "the processed task requests" => [profile_link, -> { task_request(true) && volunteer_task_requests_path }],
    "a task's responsible staff" => ["a.small[href='/jeanluc']", -> { join("Admin") && volunteer_task_path(task) }],
    "a task's volunteers" => ["a.small[href='/jeanluc']", -> { join("Volunteer") && volunteer_task_path(task) }],
    "the task cards" => [".card-footer strong", -> { join("Admin") && volunteer_tasks_path }],
    "the shadowing shifts" => [profile_link, lambda do
      create(:shadowing_hour, user: person, space: space)
      shadowing_shifts_volunteers_path
    end]
  }

  pages.each do |page_name, (selector, path)|
    it "on #{page_name}" do
      log_in!(viewer)

      names = shown(instance_exec(&path), selector)

      expect(names).not_to be_empty
      expect(names.uniq).to eq([typed])
    end
  end

  it "on a trainer's own training sessions page" do
    log_in!(person)

    expect(shown(staff_training_sessions_path, "h2 strong")).to eq(["#{typed}'s"])
  end

  it "in the questions that ask before a task request is approved or denied" do
    log_in!(viewer)
    task_request(nil)

    get volunteer_task_requests_path

    messages = Nokogiri::HTML(response.body).css("[data-confirmation-message-value]")
      .map { |button| button["data-confirmation-message-value"] }
    expect(messages.grep(/#{Regexp.escape(typed)}/).size).to eq(2)
  end

  # What a page or a mail does with an account that was deleted does not change with the spelling.
  describe "a deleted account's name" do
    let(:person) { create(:user, :regular_user, name: "Dana Deleted", username: "danadeleted") }

    before { log_in!(viewer) }

    it "stays on the demoted certifications, marked and not linked" do
      create(:certification, user: person).deactivate(viewer, "Unsafe")
      person.update_columns(deleted: true)

      expect(shown(demotions_admin_certifications_path, "td.username")).to eq(["Dana Deleted (deleted account)"])
      expect(response.body).not_to include("href=\"/danadeleted\"")
    end

    it "is left off the questions, which say the user was deleted" do
      training = create(:training, spaces: [create(:space)])
      viewer.update!(space: training.spaces.first)
      create(:question, user: person, trainings: [training])
      person.update_columns(deleted: true)

      expect(shown(questions_path, "td.username")).to eq(["Deleted user"])
    end
  end

  describe "in mails" do
    let(:staff) { create(:user, :staff, name: "Grace Hopper") }

    def deliver(mail)
      perform_enqueued_jobs { mail.deliver_later }
      ActionMailer::Base.deliveries.last
    end

    def text(mail) = CGI.unescapeHTML(mail.body.decoded)

    { "en" => "Jean-Luc finished an exam", "fr" => "Jean-Luc a terminé un examen" }.each do |locale, subject|
      it "about a finished exam, in #{locale}, naming the trainee in full in the text" do
        staff.update!(locale: locale)
        session = create(:training_session, user: staff)
        exam = create(:exam, user: person, training_session: session, status: "passed", score: 90)

        mail = deliver(MsrMailer.exam_results_staff(person, exam))

        expect(mail.subject).to eq(subject)
        expect(text(mail)).to include(typed)
      end

      it "about someone joining a task, in #{locale}" do
        staff.update!(locale: locale)

        mail = deliver(MsrMailer.send_notification_to_staff_for_joining_task(task.id, person.id, staff.id))

        expect(text(mail)).to include("<b>#{typed}</b>")
      end
    end
  end
end
