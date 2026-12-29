require "rails_helper"

# Chunk 12: Staff::TrainingSessionsController (training-specific part of the
# staff area: trainers run sessions, enrol users, certify trainees).
# StaffAreaController#ensure_staff: guests -> /login?back_to=, regular users ->
# root with "You cannot access this area.". Session-scoped actions then run
# `verify_ownership`: only the session's trainer or an admin (other staff are
# sent to new_staff_training_session_path with "Can't access training session").
# Spaces/scheduling belongs to chunk 14.

RSpec.describe "Staff training sessions", type: :request, mutant_expression: "Staff::TrainingSessionsController*" do
  let(:space) { create(:space) }
  let(:training) { create(:training, spaces: [space]) }
  # The trainer is assigned to the space; admins are assigned nowhere and may work in any space.
  let!(:trainer) { create(:user, :staff).tap { |u| StaffSpace.create!(user: u, space: space) } }
  let!(:record) { create(:training_session, user: trainer, training: training, space: space, level: "Beginner") }
  let(:student) { create(:user, :regular_user) }

  def create_params(overrides = {})
    { training_id: training.id, course: "no course", level: "Intermediate",
      training_session: { space_id: space.id }, training_session_users: [student.id] }.merge(overrides)
  end

  describe "new form for staff not assigned to any space", mutant_expression: "Staff::TrainingSessionsController#new" do
    it "shows the form for their saved space" do
      loner = create(:user, :staff)
      loner.update_columns(space_id: space.id)
      log_in!(loner)
      get new_staff_training_session_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(I18n.t("common.no_assigned_spaces"))
    end
  end

  describe "signed in column of the users inside", mutant_expression: "Staff::TrainingSessionsController#new" do
    include ActiveSupport::Testing::TimeHelpers

    it "shows when the newest visit, in any space, started" do
      travel_to(Time.zone.local(2026, 3, 10, 12)) do
        other = create(:space)
        inside = create(:user, :regular_user)
        create(:lab_session, user: inside, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
        create(:lab_session, user: inside, space: other, sign_in_time: 3.days.ago, sign_out_time: 3.days.ago + 1.hour)
        log_in!(trainer)

        get new_staff_training_session_path(space_id: space.id)

        cell = Nokogiri::HTML(response.body).at_css("#staff-users-table td.signed-in-cell")
        expect(cell.text.squish).to eq("3 days ago")
      end
    end
  end

  describe "role matrix",
    mutant_expression: [
      "Staff::TrainingSessionsController#index",
      "Staff::TrainingSessionsController#new",
      "Staff::TrainingSessionsController#create",
      "Staff::TrainingSessionsController#show",
      "Staff::TrainingSessionsController#update",
      "Staff::TrainingSessionsController#certify_trainees",
      "Staff::TrainingSessionsController#revoke_certification",
      "Staff::TrainingSessionsController#destroy",
      "Staff::TrainingSessionsController#training_report",
    ] do
    let!(:trainee_certification) { create(:certification, user: student, training_session: record, training: training) }

    let(:calls) do
      {
        index: -> { get staff_training_sessions_path },
        new: -> { get new_staff_training_session_path },
        create: -> { post staff_training_sessions_path, params: create_params },
        show: -> { get staff_training_session_path(record) },
        update: -> { patch staff_training_session_path(record), params: { changed_params: { level: "Advanced" } } },
        certify: -> { post certify_trainees_staff_training_session_path(record) },
        revoke: lambda {
          delete revoke_certification_staff_training_session_path(record), params: { cert_id: trainee_certification.id }
        },
        destroy: -> { delete staff_training_session_path(record) },
        report: -> { get training_report_staff_training_session_path(record) }
      }
    end

    it "sends a guest to login with back_to on every action and changes nothing" do
      calls.each_value do |call|
        expect { instance_exec(&call) }.not_to change { [TrainingSession.count, Certification.count, record.reload.level] }
        expect(response).to have_http_status(:found)
        # back_to is stored only for replayable (GET) requests; other verbs get a bare /login
        expect(response.location).to(
          integration_session.request.get? ? start_with("http://www.example.com/login?back_to=") : eq("http://www.example.com/login")
        )
      end
    end

    %i[regular volunteer].each do |role|
      it "bounces a #{role} to root with an alert on every action and changes nothing" do
        sign_in_as(role)
        calls.each_value do |call|
          expect { instance_exec(&call) }.not_to change { [TrainingSession.count, Certification.count, record.reload.level] }
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq("You don't have access to that page.")
        end
      end
    end

    it "refuses the JSON form data to a guest, a regular user and a volunteer without any email" do
      student_email = create(:user, :regular_user).email
      get new_staff_training_session_path(format: :json)
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("http://www.example.com/login")
      expect(response.body).not_to include(student_email)
      %i[regular volunteer].each do |role|
        sign_in_as(role)
        get new_staff_training_session_path(format: :json)
        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include(student_email)
        expect(response.body).not_to include("@")
      end
    end

    it "bounces a staff member who is not the trainer from show/update/certify/destroy, to the new-session page" do
      sign_in_as(:staff)
      [calls[:show], calls[:update], calls[:certify], calls[:revoke], calls[:destroy], calls[:report]].each do |call|
        expect { instance_exec(&call) }.not_to change { [TrainingSession.count, Certification.count, record.reload.level] }
        expect(response).to redirect_to(new_staff_training_session_path)
        expect(flash[:alert]).to eq("Can't access training session")
      end
      expect(trainee_certification.reload).to be_active
    end
  end

  describe "as the trainer" do
    before { log_in!(trainer) }

    describe "GET index", mutant_expression: "Staff::TrainingSessionsController#index" do
      it "lists only my sessions (html) and exposes them as JSON with nested data" do
        create(:training_session, user: create(:user, :staff))
        get staff_training_sessions_path
        expect(response).to have_http_status(:ok)
        get staff_training_sessions_path(format: :json)
        body = JSON.parse(response.body)
        expect(body.map { |s| s["id"] }).to eq([record.id])
        expect(body.first.keys).to include("training", "space", "certifications", "users", "level")
      end

      it "limits the JSON users to id, username, name, email and role" do
        record.users << student
        get staff_training_sessions_path(format: :json)
        user = JSON.parse(response.body).first["users"].first
        expect(user.keys).to match_array(%w[id username name email role])
      end

      context "with a certified trainee" do
        before do
          record.users << student
          create(:certification, training_session: record, training: training, user: student)
        end

        def json_session
          get staff_training_sessions_path(format: :json)
          response.parsed_body.sole
        end

        it "keeps the values the staff app reads from a session" do
          session = json_session
          expect(response).to have_http_status(:ok)
          expect(session.slice("id", "course", "level", "updated_at"))
            .to eq(record.reload.as_json.slice("id", "course", "level", "updated_at"))
          expect(session["training"].slice("id", "name_en")).to eq("id" => training.id, "name_en" => training.name_en)
          expect(session["space"].slice("id", "name")).to eq("id" => space.id, "name" => space.name)
          expect(session["certifications"].map { |c| c.slice("active", "user_id") })
            .to eq([{ "active" => true, "user_id" => student.id }])
          expect(session["users"]).to eq([{ "id" => student.id, "username" => student.username, "name" => student.name,
                                            "email" => student.email, "role" => "regular_user" }])
        end

        it "holds only those fields of the session, its training, its space and its certifications" do
          session = json_session
          expect(session.keys).to match_array(%w[id course level updated_at training space certifications users])
          expect(session["training"].keys).to match_array(%w[id name_en])
          expect(session["space"].keys).to match_array(%w[id name])
          expect(session["certifications"].sole.keys).to match_array(%w[active user_id])
        end

        it "names the fields the API's session does, and each user's role besides" do
          api = Api::V1::TrainingSessionSerializer.call(record.reload).as_json
          session = json_session
          expect(session.keys).to match_array(api.keys)
          %w[training space].each { |part| expect(session[part].keys).to match_array(api[part].keys) }
          expect(session["certifications"].sole.keys).to match_array(api["certifications"].sole.keys)
          expect(session["users"].sole.keys).to match_array(api["users"].sole.keys + ["role"])
        end
      end

      def listed_session_ids
        Nokogiri::HTML(response.body).css("td.action-cell a.btn-success").map { |a| a["href"][%r{/(\d+)\z}, 1].to_i }
      end

      # Bullet under CI=1 raises if the preload of the associations the page reads is removed.
      it "lists only my sessions in the page, newest first" do
        older = create(:training_session, user: trainer, training: training, space: space)
        older.update_columns(created_at: 2.days.ago)
        record.update_columns(created_at: 1.day.ago)
        newer = create(:training_session, user: trainer, training: training, space: space)
        newer.update_columns(created_at: 1.hour.from_now)
        [record, older, newer].each do |session|
          session.users << create(:user, :regular_user)
          create(:certification, training_session: session, training: training, user: create(:user, :regular_user))
        end
        create(:training_session, user: create(:user, :staff))

        get staff_training_sessions_path

        expect(response).to have_http_status(:ok)
        expect(listed_session_ids).to eq([newer.id, record.id, older.id])
      end

      # The sessions of the trainer, `record` the first of them, each dated by a [created, changed] pair of days ago.
      def sessions_dated(*days_ago)
        days_ago.zip([record]).map do |(created, changed), session|
          session ||= create(:training_session, user: trainer, training: training, space: space)
          session.tap { |dated| dated.update_columns(created_at: created.days.ago, updated_at: changed.days.ago) }
        end
      end

      it "lists the page newest first, whenever each session was last changed" do
        second, newest, oldest = sessions_dated([2, 2], [1, 3], [3, 1])

        get staff_training_sessions_path

        expect(listed_session_ids).to eq([newest.id, second.id, oldest.id])
      end

      it "lists sessions of the page created at the same time with the one made last first" do
        travel_to(Time.zone.local(2026, 3, 10, 12)) do
          first, second, third = sessions_dated([1, 1], [1, 2], [1, 3])

          get staff_training_sessions_path

          expect(listed_session_ids).to eq([third.id, second.id, first.id])
        end
      end

      it "keeps the JSON in the order of the last change, newest first" do
        second, newest, oldest = sessions_dated([2, 2], [1, 3], [3, 1])

        get staff_training_sessions_path(format: :json)

        expect(response.parsed_body.map { |session| session["id"] }).to eq([oldest.id, second.id, newest.id])
      end

      it "asks the database as often for the JSON of five sessions as for that of two" do
        attended = lambda do |session|
          create(:certification, user: create(:user, :regular_user), training_session: session, training: training)
          session.users << create(:user, :regular_user)
        end
        another = -> { attended.call(create(:training_session, user: trainer, training: training, space: space)) }
        attended.call(record)
        another.call
        get staff_training_sessions_path(format: :json) # warm up (caches, constants)
        two = count_queries { get staff_training_sessions_path(format: :json) }
        3.times { another.call }

        expect(count_queries { get staff_training_sessions_path(format: :json) }).to eq(two)
        expect(response.parsed_body.map { |session| [session["users"].size, session["certifications"].size] })
          .to eq([[1, 1]] * 5)
      end

      it "shows 50 sessions per page and the rest on the next page" do
        create_list(:training_session, 50, user: trainer, training: training, space: space)

        get staff_training_sessions_path
        first_page = listed_session_ids
        get staff_training_sessions_path(page: 2)

        expect(first_page.size).to eq(50)
        expect(listed_session_ids.size).to eq(1)
        expect(first_page + listed_session_ids).to match_array(TrainingSession.where(user_id: trainer.id).ids)
      end
    end

    describe "GET new", mutant_expression: "Staff::TrainingSessionsController#new" do
      it "renders the form posting a new session to the create action, with the space and the field names" do
        get new_staff_training_session_path
        expect(response).to have_http_status(:ok)
        form = Nokogiri::HTML(response.body).at_css("form#new_training_session")
        expect(form["action"]).to eq(staff_training_sessions_path)
        expect(form["method"]).to eq("post")
        expect(form.at_css("input[type=hidden][name='training_session[space_id]']")["value"]).to eq(space.id.to_s)
        expect(form.css("select").map { |select| select["name"] }).to include("training_id", "level", "course")
        expect(form.css("select[name=training_id] option").map { |o| o["value"] }).to include(training.id.to_s)
      end

      it "answers the JSON used by the form: trainings of the space, levels, course names, staff, signed-in users" do
        get new_staff_training_session_path(format: :json)
        body = JSON.parse(response.body)
        expect(body.keys).to match_array(%w[trainings level course_names admins users])
        expect(body["level"]).to eq(%w[Beginner Intermediate Advanced])
      end

      it "fills the JSON with exact ids, names and emails" do
        CourseName.find_or_create_by!(name: "ENG 101")
        create(:lab_session, user: student, space: space, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.from_now)
        other_staff = create(:user, :admin)
        create(:user, :regular_user)

        get new_staff_training_session_path(format: :json)

        body = JSON.parse(response.body)
        expect(body["trainings"]).to eq([[training.id, training.name_en]])
        expect(body["course_names"]).to eq(CourseName.pluck(:name))
        expect(body["admins"]).to match_array([[trainer.id, trainer.name], [other_staff.id, other_staff.name]])
        expect(body["users"]).to eq([[student.id, student.name, student.email]])
      end
    end

    describe "POST create", mutant_expression: "Staff::TrainingSessionsController#create" do
      it "creates a session owned by the current staff member with the enrolled users and redirects to it" do
        expect { post staff_training_sessions_path, params: create_params }.to change(TrainingSession, :count).by(1)
        created = TrainingSession.unscoped.order(:id).last
        expect(response).to redirect_to(staff_training_session_path(created.id))
        expect(created).to have_attributes(user_id: trainer.id, training_id: training.id, level: "Intermediate", space_id: space.id)
        expect(created.users).to eq([student])
        expect(created.course).to be_nil # "no course" is nulled
      end

      it "links the CourseName when the course matches one" do
        course = create(:course_name, name: "Orientation")
        post staff_training_sessions_path, params: create_params(course: "Orientation")
        created = TrainingSession.unscoped.order(:id).last
        expect(created.course_name).to eq(course)
        expect(created.course).to eq("Orientation")
      end

      it "answers JSON { id, created: true }" do
        post staff_training_sessions_path(format: :json), params: create_params
        expect(JSON.parse(response.body)).to eq("id" => TrainingSession.unscoped.order(:id).last.id, "created" => true)
      end

      it "redirects back with an alert (html) / created:false (json) when invalid" do
        expect { post staff_training_sessions_path, params: create_params(level: "") }.not_to change(TrainingSession, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("The training session was not created. Level is required")
        post staff_training_sessions_path(format: :json), params: create_params(level: "")
        expect(JSON.parse(response.body)).to match(
          "created" => false, "error" => "The training session was not created. Level is required", "reference" => be_a(String)
        )
      end

      it "lets staff send their own id as the instructor" do
        expect { post staff_training_sessions_path(format: :json), params: create_params(user_id: trainer.id) }
          .to change(TrainingSession, :count).by(1)
        expect(TrainingSession.unscoped.order(:id).last.user_id).to eq(trainer.id)
      end

      it "answers JSON with both problems, each as a sentence, when two fields are missing" do
        expect { post staff_training_sessions_path(format: :json), params: create_params(training_id: "", level: "") }
          .not_to change(TrainingSession, :count)

        expect(response).to have_http_status(:ok)
        error = "The training session was not created. Training is required. Level is required."
        expect(response.parsed_body).to match("created" => false, "error" => error, "reference" => be_a(String))
      end

      it "refuses staff naming another instructor, with a message, creating nothing" do
        other = create(:user, :staff)
        message = "Only an admin can choose another instructor."
        expect { post staff_training_sessions_path, params: create_params(user_id: other.id) }
          .not_to change(TrainingSession, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(message)
        post staff_training_sessions_path(format: :json), params: create_params(user_id: other.id)
        expect(JSON.parse(response.body)).to match("created" => false, "error" => message, "reference" => be_a(String))
      end

      it "lets staff open a session in a space they are not assigned to" do
        elsewhere = create(:space)
        training.spaces << elsewhere
        expect { post staff_training_sessions_path, params: create_params(training_session: { space_id: elsewhere.id }) }
          .to change { TrainingSession.where(space: elsewhere).count }.by(1)
      end

      it "refuses staff naming an instructor that is not a user at all" do
        expect { post staff_training_sessions_path(format: :json), params: create_params(user_id: 0) }
          .not_to change(TrainingSession, :count)
        expect(JSON.parse(response.body)).to include("created" => false)
      end

      it "refuses a level that is not one of the levels" do
        expect { post staff_training_sessions_path, params: create_params(level: "Wizard") }
          .not_to change(TrainingSession, :count)
        expect(flash[:alert]).to eq("The training session was not created. Level must be one of Beginner, Intermediate, Advanced")
      end

      it "refuses a training that is not offered in the space" do
        elsewhere = create(:training)
        expect { post staff_training_sessions_path, params: create_params(training_id: elsewhere.id) }
          .not_to change(TrainingSession, :count)
        expect(flash[:alert]).to eq("The training session was not created. Training is not offered in this space")
      end

      it "refuses a course longer than 255 characters" do
        expect { post staff_training_sessions_path, params: create_params(course: "x" * 256) }
          .not_to change(TrainingSession, :count)
        expect(flash[:alert]).to include("Course must be a string of at most 255 characters")
      end
    end

    describe "GET show", mutant_expression: "Staff::TrainingSessionsController#show" do
      it "renders the session" do
        record.users << student
        get staff_training_session_path(record)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(student.name)
      end

      # Exams are not sent from this page for now; the send action itself is unchanged.
      it "does not offer Send Exams, also when the training has enough questions" do
        record.users << student
        # ten questions: the most any environment asks an exam to hold
        create_list(:question, 10, level: record.level, trainings: [training])
        send_path = create_from_training_exams_path(training_session_id: record.id)
        get staff_training_session_path(record)
        expect(response.body).to include(certify_trainees_staff_training_session_path(record))
        expect(response.body).not_to include("Send Exams")
        expect(response.body).not_to include(CGI.escapeHTML(send_path))
      end

      # certify_user returns an existing certification of another
      # session, so the Training's Cert. column looks at the training, not this session.
      it "shows the training in Training's Cert. when the student holds it from another session" do
        record.users << student
        other = create(:training_session, user: trainer, training: training, space: space, level: "Beginner")
        create(:certification, user: student, training_session: other, training: training, level: "Beginner")
        get staff_training_session_path(record)
        expect(response.body).to include("<td>#{ERB::Util.html_escape(training.name)}</td>")
      end

      it "shows None in Training's Cert. when the student only holds another level" do
        record.users << student
        other = create(:training_session, user: trainer, training: training, space: space, level: "Advanced")
        create(:certification, user: student, training_session: other, training: training, level: "Advanced")
        get staff_training_session_path(record)
        expect(response.body).to include("<td>None</td>")
        expect(response.body).not_to include("<td>#{ERB::Util.html_escape(training.name)}</td>")
      end

      # finishing an expired exam is blocked and nothing grades
      # it, so staff must be able to resend it or the trainee is locked out.
      describe "Resend Exam",
        mutant_expression: ["Staff::TrainingSessionsController#show", "ExamsController#create_for_single_user"] do
        let(:resend_path) do
          create_for_single_user_exams_path(training_session_id: record.id, user_id: student.id)
        end

        before { record.users << student }

        def exam_with(status:, expired_at: 3.days.from_now, session: record)
          create(:exam, user: student, training_session: session, status: status, expired_at: expired_at)
        end

        it "is offered for an expired exam that was never graded" do
          exam_with(status: Exam::STATUS[:incomplete], expired_at: 1.hour.ago)
          get staff_training_session_path(record)
          expect(response.body).to include("Resend Exam").and include(CGI.escapeHTML(resend_path))
        end

        it "is offered for a failed exam, also when the student has exams in other sessions" do
          exam_with(status: Exam::STATUS[:failed])
          other = create(:training_session, user: trainer, training: training, space: space)
          2.times { exam_with(status: Exam::STATUS[:passed], session: other) }
          get staff_training_session_path(record)
          expect(response.body).to include("Resend Exam")
        end

        it "is not offered for an exam that is still open, or passed" do
          exam_with(status: Exam::STATUS[:incomplete])
          get staff_training_session_path(record)
          expect(response.body).not_to include("Resend Exam")
          Exam.destroy_all
          exam_with(status: Exam::STATUS[:passed], expired_at: 1.hour.ago)
          get staff_training_session_path(record)
          expect(response.body).not_to include("Resend Exam")
        end

        it "is not offered once the session already has two exams for the student" do
          exam_with(status: Exam::STATUS[:failed])
          exam_with(status: Exam::STATUS[:incomplete], expired_at: 1.hour.ago)
          get staff_training_session_path(record)
          expect(response.body).not_to include("Resend Exam")
        end

        it "sends a fresh exam without certifying anyone" do
          training.questions << create(:question, level: record.level)
          exam_with(status: Exam::STATUS[:incomplete], expired_at: 1.hour.ago)
          expect { post resend_path }.to change { student.exams.count }.by(1).and change(Certification, :count).by(0)
          expect(student.exams.order(:id).last).to be_open_for_answers
        end
      end

      it "answers 404 for an unknown session" do
        get staff_training_session_path(0)
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "PATCH update", mutant_expression: "Staff::TrainingSessionsController#update" do
      it "updates level/course and enrols added users by username (deduplicated)" do
        patch staff_training_session_path(record),
              params: { changed_params: { level: "Advanced" }, added_users: [student.username, student.username] }
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Training session updated succesfully")
        expect(record.reload.level).to eq("Advanced")
        expect(record.users).to eq([student])
      end

      it "gives the validation reason when the update is refused" do
        patch staff_training_session_path(record), params: { changed_params: { training_id: 0 } }
        expect(flash[:alert]).to eq("The training session was not updated. Training is required")
        expect(record.reload.training_id).to eq(training.id)
      end

      it "refuses a level the form does not offer with a message and keeps the level" do
        patch staff_training_session_path(record), params: { changed_params: { level: "Expert" } }
        expect(flash[:alert]).to eq("The training session was not updated. Level must be one of Beginner, Intermediate, Advanced")
        expect(record.reload.level).to eq("Beginner")
      end

      context "when the session already awarded certifications" do
        let!(:awarded) do
          create(:training_session_with_certifications, user: trainer, training: training, space: space, level: "Beginner")
        end

        it "refuses a new training, level or trainer with a message and changes nothing" do
          other = create(:training, spaces: [space])
          before = awarded.reload.attributes.slice("training_id", "level", "user_id")
          [{ level: "Advanced" }, { training_id: other.id }, { user_id: create(:user, :staff).id }].each do |changes|
            patch staff_training_session_path(awarded), params: { changed_params: changes, added_users: [student.username] }
            expect(flash[:alert]).to eq("The training, level and trainer of a completed training session cannot be changed.")
          end
          expect(awarded.reload.attributes.slice("training_id", "level", "user_id")).to eq(before)
          expect(awarded.users).not_to include(student)
          expect(awarded.certifications.map(&:level).uniq).to eq(["Beginner"])
        end

        it "still accepts a course change" do
          create(:course_name, name: "Intro")
          patch staff_training_session_path(awarded), params: { changed_params: { course: "Intro" } }
          expect(flash[:notice]).to eq("Training session updated succesfully")
          expect(awarded.reload.course).to eq("Intro")
        end

        it "hides the edit form on the session page" do
          get staff_training_session_path(awarded)
          expect(response.body).not_to include("changed_params[level]")
          get staff_training_session_path(record)
          expect(response.body).to include("changed_params[level]")
        end
      end

      it "answers 404 for a session that no longer exists" do
        id = record.id
        record.destroy
        patch staff_training_session_path(id), params: { changed_params: { level: "Advanced" } }
        expect(response).to have_http_status(:not_found)
      end

      it "drops users by username and deactivates their certification of this session, keeping the row" do
        record.users << student
        cert = create(:certification, user: student, training_session: record, training: training)
        expect(record.reload.editable?).to be(false)
        patch staff_training_session_path(record), params: { changed_params: { level: "Beginner" }, dropped_users: [student.username] }
        expect(record.reload.users).to be_empty
        kept = Certification.unscoped.find(cert.id)
        expect([kept.active, kept.demotion_staff, kept.demotion_reason]).to eq([false, trainer, Certification::TRAINER_REMOVED_REASON])
        expect(student.certifications.reload).to be_empty
      end

      it "certifies a dropped trainee again once they are re-added" do
        record.users << student
        old = create(:certification, user: student, training_session: record, training: training)
        patch staff_training_session_path(record), params: { changed_params: { level: "Beginner" }, dropped_users: [student.username] }
        patch staff_training_session_path(record), params: { changed_params: { level: "Beginner" }, added_users: [student.username] }
        expect { post certify_trainees_staff_training_session_path(record) }.to change { student.certifications.reload.count }.from(0).to(1)
        expect(student.certifications.first.id).not_to eq(old.id)
        expect(Certification.unscoped.find(old.id).active).to be(false)
      end

      it "removes a trainee through the remove link rendered on the session page" do
        record.users << student
        get staff_training_session_path(record)
        href = Nokogiri::HTML(response.body).at_css("td.action-cell a.x-button")["href"]
        patch href
        expect(record.reload.users).to be_empty
      end

      it "changes nothing when the session cannot be saved: no user added or dropped" do
        enrolled = create(:user, :regular_user)
        record.users << enrolled
        patch staff_training_session_path(record),
              params: { changed_params: { training_id: 0 }, added_users: [student.username], dropped_users: [enrolled.username] }
        expect(flash[:alert]).to eq("The training session was not updated. Training is required")
        expect(record.reload.users).to eq([enrolled])
      end

      it "keeps the certification of a dropped trainee active when the session cannot be saved" do
        record.users << student
        cert = create(:certification, user: student, training_session: record, training: training)
        trainer.update_column(:role, "regular_user")
        log_in!(create(:user, :admin))
        patch staff_training_session_path(record), params: { changed_params: { level: "Beginner" }, dropped_users: [student.username] }
        expect(flash[:alert]).to start_with("The training session was not updated.")
        expect(record.reload.users).to eq([student])
        expect(Certification.unscoped.find(cert.id).active).to be(true)
      end

      it "changes nothing and says so when a dropped trainee's certification cannot be deactivated" do
        record.users << student
        cert = create(:certification, user: student, training_session: record, training: training)
        # No stored certification can be made to refuse an update, so its deactivation is refused at the model boundary.
        allow(TrainingSession).to receive(:find).and_wrap_original do |original, *args|
          original.call(*args).tap do |found|
            held = Certification.where(training_session_id: found.id)
            allow(held).to receive(:find_by).and_wrap_original do |find_by, **conditions|
              find_by.call(**conditions).tap do |c|
                allow(c).to receive(:deactivate) { c.errors.add(:base, "It is locked") && false }
              end
            end
            allow(found).to receive(:certifications).and_return(held)
          end
        end
        patch staff_training_session_path(record),
              params: {
                changed_params: { course: "Changed" },
                added_users: [create(:user).username],
                dropped_users: [student.username]
              }
        expect(flash[:alert]).to eq(
          "The training session was not updated and nothing was changed. " \
            "The certification of #{student.username} could not be removed."
        )
        expect(flash[:notice]).to be_nil
        expect(record.reload.course).not_to eq("Changed")
        expect(record.users).to eq([student])
        expect(Certification.find(cert.id)).to be_active
      end

      it "refuses to change the trainer unless admin" do
        other = create(:user, :staff)
        patch staff_training_session_path(record), params: { changed_params: { user_id: other.id } }
        expect(flash[:alert]).to eq("You're not an admin.")
        expect(record.reload.user).to eq(trainer)
      end

      it "redirects to root with the ParameterMissing message without changed_params" do
        patch staff_training_session_path(record)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to include("changed_params")
      end
    end

    describe "POST certify_trainees", mutant_expression: "Staff::TrainingSessionsController#certify_trainees" do
      let(:second) { create(:user, :regular_user) }

      before { record.users << [student, second] }

      it "certifies every enrolled user at the session level and redirects with a notice (html)" do
        expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(2)
        expect(response).to redirect_to(staff_dashboard_index_path)
        expect(flash[:notice]).to eq("Training Session Completed Successfully")
        expect(student.certifications.map { |c| [c.training_session, c.level] }).to eq([[record, "Beginner"]])
      end

      %w[Intermediate Advanced].each do |level|
        it "certifies at the session level #{level}, not a fixed one" do
          record.update!(level: level)
          post certify_trainees_staff_training_session_path(record)
          expect(Certification.where(training_session: record).pluck(:level)).to eq([level, level])
        end
      end

      it "skips users who already hold that training at that level and counts the duplicates" do
        create(:certification, user: student, training_session: create(:training_session, training: training, user: trainer, space: space, level: "Beginner"), training: training, level: "Beginner")
        expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(1)
        expect(flash[:notice]).to eq("Training Session Completed Successfully (1 duplicates skipped)")
      end

      # the repeat check also sees project-granted certifications (no session)
      it "skips a user who already holds that training and level from a proficient project" do
        project = create(:proficient_project, training: training)
        granted = create(:certification, user: student, training_session: nil, training: nil, level: "Beginner")
        create(:proficient_project_session, certification: granted, user: student,
                                            proficient_project: project, level: "Beginner")
        expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(1)
        expect(flash[:notice]).to eq("Training Session Completed Successfully (1 duplicates skipped)")
        expect(student.certifications.count).to eq(1)
      end

      it "still certifies a user whose project certification is for another level" do
        project = create(:proficient_project, training: training)
        granted = create(:certification, user: student, training_session: nil, training: nil, level: "Advanced")
        create(:proficient_project_session, certification: granted, user: student,
                                            proficient_project: project, level: "Advanced")
        expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(2)
      end

      it "is idempotent: a second run certifies nobody new" do
        post certify_trainees_staff_training_session_path(record)
        expect { post certify_trainees_staff_training_session_path(record) }.not_to change(Certification, :count)
        expect(flash[:notice]).to eq("Training Session Completed Successfully (2 duplicates skipped)")
      end

      it "answers JSON { certified: true }" do
        post certify_trainees_staff_training_session_path(record, format: :json)
        expect(JSON.parse(response.body)).to eq("certified" => true)
      end

      it "does not require an exam pass: certification is a manual staff decision" do
        expect(Exam.where(user: student)).to be_empty
        expect { post certify_trainees_staff_training_session_path(record) }
        .to change { student.certifications.count }.by(1)
      end

      context "when trainees' accounts are deleted" do
        def delete_accounts(*users) = users.each { |user| user.update_columns(deleted: true) }

        it "says that one deleted account was skipped" do
          delete_accounts(second)

          expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(1)
          expect(flash[:notice]).to eq("Training Session Completed Successfully (1 deleted account skipped)")
        end

        it "says how many when there are several" do
          delete_accounts(student, second)

          post certify_trainees_staff_training_session_path(record)
          expect(flash[:notice]).to eq("Training Session Completed Successfully (2 deleted accounts skipped)")
        end

        it "puts the note between the duplicates and the trainer's own" do
          third = create(:user, :regular_user)
          record.users << [third, trainer]
          post certify_trainees_staff_training_session_path(record)
          delete_accounts(second)

          post certify_trainees_staff_training_session_path(record)
          expect(flash[:notice]).to eq("Training Session Completed Successfully (2 duplicates skipped) " \
                                       "(1 deleted account skipped) (you can't certify yourself)")
        end

        it "answers JSON { certified: true } and nothing else" do
          delete_accounts(second)

          post certify_trainees_staff_training_session_path(record, format: :json)
          expect(JSON.parse(response.body)).to eq("certified" => true)
        end
      end

      context "when one trainee's certification cannot be saved" do
        # Every trainee shares the session's level, so no stored data makes only one fail: the second
        # trainee's save is refused at the model boundary.
        before do
          allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
            original.call(**attributes).tap do |cert|
              next unless cert.user_id == second.id

              allow(cert).to receive(:save) { cert.errors.add(:base, "It is locked") && false }
            end
          end
        end

        it "certifies nobody and alerts with the trainee and the reason (html)" do
          expect { post certify_trainees_staff_training_session_path(record) }.not_to change(Certification, :count)
          expect(response).to redirect_to(staff_dashboard_index_path)
          expect(flash[:alert]).to eq("No one was certified. #{second.username}: It is locked")
          expect(flash[:notice]).to be_nil
        end

        it "certifies nobody and answers JSON { certified: false }" do
          expect { post certify_trainees_staff_training_session_path(record, format: :json) }
            .not_to change(Certification, :count)
          expect(JSON.parse(response.body)).to eq("certified" => false)
        end
      end

      context "when the instructor is among the trainees" do
        before { record.users << trainer }

        it "certifies the others but not the instructor, and says so in the notice" do
          expect { post certify_trainees_staff_training_session_path(record) }.to change(Certification, :count).by(2)
          expect(trainer.certifications.count).to eq(0)
          expect(student.certifications.count).to eq(1)
          expect(flash[:notice]).to eq("Training Session Completed Successfully (you can't certify yourself)")
          expect(flash[:alert]).to be_nil
        end

        it "combines the duplicate and self-skip notes" do
          post certify_trainees_staff_training_session_path(record)
          post certify_trainees_staff_training_session_path(record)
          expect(flash[:notice]).to eq("Training Session Completed Successfully (2 duplicates skipped) (you can't certify yourself)")
        end

        it "answers JSON certified true" do
          post certify_trainees_staff_training_session_path(record, format: :json)
          expect(JSON.parse(response.body)).to eq("certified" => true)
        end
      end
    end

    describe "DELETE revoke_certification",
      mutant_expression: "Staff::TrainingSessionsController#revoke_certification" do
      # the certification is looked up through the URL's session, so another session's certification is a 404
      it "does not delete a certification that belongs to another trainer's session" do
        foreign_session = create(:training_session, user: create(:user, :staff))
        cert = create(:certification, user: student, training_session: foreign_session, training: foreign_session.training)
        expect { delete revoke_certification_staff_training_session_path(record), params: { cert_id: cert.id } }
          .not_to change { Certification.unscoped.count }
        expect(response).to have_http_status(:not_found)
      end

      it "deactivates a certification of the session in the URL and keeps the row" do
        cert = create(:certification, user: student, training_session: record, training: training)
        expect { delete revoke_certification_staff_training_session_path(record), params: { cert_id: cert.id } }
          .not_to change { Certification.unscoped.count }
        kept = Certification.unscoped.find(cert.id)
        expect([kept.active, kept.demotion_staff, kept.demotion_reason]).to eq([false, trainer, Certification::TRAINER_REMOVED_REASON])
        expect(response).to redirect_to(user_path(student.username))
        expect(flash[:notice]).to eq("Revoked Successfully")
      end

      it "keeps the certification active and gives the reason when it cannot be deactivated" do
        cert = create(:certification, user: student, training_session: record, training: training)
        allow_any_instance_of(Certification).to receive(:deactivate) { |c| c.errors.add(:base, "It is locked") && false }
        delete revoke_certification_staff_training_session_path(record), params: { cert_id: cert.id }
        expect(Certification.unscoped.find(cert.id).active).to be(true)
        expect(flash[:alert]).to eq("The certification was not removed. It is locked")
      end

      it "answers 404 for an unknown certification" do
        delete revoke_certification_staff_training_session_path(record), params: { cert_id: 0 }
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "DELETE destroy", mutant_expression: "Staff::TrainingSessionsController#destroy" do
      let(:refusal_en) do
        "The training session was not deleted. " \
          "This training session has awarded certifications or has exams, so it cannot be deleted."
      end
      let(:refusal_fr) do
        "La séance de formation n'a pas été supprimée. " \
          "Cette séance de formation a délivré des certifications ou a des examens, elle ne peut donc pas être supprimée."
      end

      it "keeps the session and gives the reason when it cannot be destroyed" do
        allow_any_instance_of(TrainingSession).to receive(:destroy) { |s| s.errors.add(:base, "It is in use") && false }
        expect { delete staff_training_session_path(record) }.not_to change(TrainingSession, :count)
        expect(flash[:alert]).to eq("The training session was not deleted. It is in use")
      end

      it "keeps a session that has certifications, and the certifications" do
        cert = create(:certification, training_session: record, training: training)
        expect { delete staff_training_session_path(record) }
          .not_to change { [TrainingSession.count, Certification.unscoped.count] }
        expect(Certification.unscoped.exists?(cert.id)).to be(true)
        expect(flash[:alert]).to eq(refusal_en)
      end

      it "gives the reason in French when it has certifications" do
        create(:certification, training_session: record, training: training)
        delete staff_training_session_path(record), params: { locale: "fr" }
        expect(flash[:alert]).to eq(refusal_fr)
      end

      it "keeps a session whose only certification is demoted, and its exams" do
        cert = create(:certification, training_session: record, training: training)
        cert.update!(active: false)
        create(:exam, training_session: record)
        expect { delete staff_training_session_path(record) }
          .not_to change { [TrainingSession.count, Certification.unscoped.count, Exam.count] }
        expect(flash[:alert]).to eq(refusal_en)
      end

      it "keeps a session that has exams" do
        create(:exam, training_session: record)
        expect { delete staff_training_session_path(record) }
          .not_to change { [TrainingSession.count, Exam.count] }
        expect(flash[:alert]).to eq(refusal_en)
      end

      it "gives the reason in French when it has exams" do
        create(:exam, training_session: record)
        delete staff_training_session_path(record), params: { locale: "fr" }
        expect(flash[:alert]).to eq(refusal_fr)
      end

      it "deletes a session without certifications or exams, redirecting to the staff dashboard" do
        expect { delete staff_training_session_path(record) }
          .to change(TrainingSession, :count).by(-1)
        expect(response).to redirect_to(staff_dashboard_index_path)
        expect(flash[:notice]).to eq("Deleted Successfully")
      end
    end

    describe "GET training_report", mutant_expression: "Staff::TrainingSessionsController#training_report" do
      # the action serves only .xlsx (the dead format.html branch was removed); any other format is a 406
      it "answers 406 for the html report (xlsx only)" do
        get training_report_staff_training_session_path(record)
        expect(response).to have_http_status(:not_acceptable)
      end

      it "streams an xlsx workbook" do
        get training_report_staff_training_session_path(record, format: :xlsx)
        expect(response).to have_http_status(:ok)
        expect(response.body.bytes.first(2)).to eq([0x50, 0x4b]) # zip magic: an xlsx file
      end

      it "streams the workbook for a session with no training or space" do
        record.update_columns(training_id: nil, space_id: nil)
        get training_report_staff_training_session_path(record, format: :xlsx)
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq(SpreadsheetFile::CONTENT_TYPE)
        expect(response.body.bytes.first(2)).to eq([0x50, 0x4b])
      end
    end
  end

  describe "as admin",
    mutant_expression: [
      "Staff::TrainingSessionsController#show",
      "Staff::TrainingSessionsController#update",
      "Staff::TrainingSessionsController#destroy",
      "Staff::TrainingSessionsController#create",
    ] do
    before { log_in!(create(:user, :admin)) }

    it "can open, update and delete another trainer's session" do
      get staff_training_session_path(record)
      expect(response).to have_http_status(:ok)
      new_trainer = create(:user, :staff)
      patch staff_training_session_path(record), params: { changed_params: { user_id: new_trainer.id } }
      expect(flash[:notice]).to eq("Training session updated succesfully")
      expect(record.reload.user).to eq(new_trainer)
      expect { delete staff_training_session_path(record) }.to change(TrainingSession, :count).by(-1)
    end

    it "certifies the enrolled trainees of another trainer's session" do
      record.users << student
      expect { post certify_trainees_staff_training_session_path(record) }
        .to change { student.certifications.count }.by(1)
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:notice]).to start_with("Training Session Completed Successfully")
    end

    it "revokes a certification of another trainer's session" do
      cert = create(:certification, user: student, training_session: record, training: training)
      delete revoke_certification_staff_training_session_path(record), params: { cert_id: cert.id }
      expect(response).to redirect_to(user_path(student.username))
      expect(flash[:notice]).to eq("Revoked Successfully")
      expect(Certification.unscoped.find(cert.id)).not_to be_active
    end

    it "downloads the report of another trainer's session" do
      get training_report_staff_training_session_path(record, format: :xlsx)
      expect(response).to have_http_status(:ok)
      expect(response.body.bytes.first(2)).to eq([0x50, 0x4b])
    end

    it "opens a session whose trainer's account was soft-deleted" do
      trainer.soft_delete!
      get staff_training_session_path(record)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(trainer.name)
    end

    it "answers 404 for a session with no trainer" do
      TrainingSession.where(id: record.id).update_all(user_id: nil)
      get staff_training_session_path(record)
      expect(response).to have_http_status(:not_found)
    end

    it "creates the session as themselves when no user_id is sent" do
      post staff_training_sessions_path, params: create_params
      expect(TrainingSession.unscoped.order(:id).last.user_id).to eq(controller.send(:current_user).id)
    end

    it "opens a session in a space no one assigned them to" do
      elsewhere = create(:space)
      training.spaces << elsewhere
      expect { post staff_training_sessions_path, params: create_params(training_session: { space_id: elsewhere.id }) }
        .to change(TrainingSession, :count).by(1)
      expect(TrainingSession.unscoped.order(:id).last.space_id).to eq(elsewhere.id)
    end

    it "can create a session for another trainer by passing user_id" do
      expect { post staff_training_sessions_path, params: create_params(user_id: trainer.id) }.to change(TrainingSession, :count).by(1)
      expect(TrainingSession.unscoped.order(:id).last.user).to eq(trainer)
    end

    describe "a session whose space is missing" do
      it "still renders its page when the space reference is empty" do
        TrainingSession.where(id: record.id).update_all(space_id: nil)
        get staff_training_session_path(record)
        expect(response).to have_http_status(:ok)
      end

      it "is not created for a space id that does not exist" do
        expect { post staff_training_sessions_path, params: create_params(training_session: { space_id: 0 }, user_id: trainer.id) }
          .not_to change(TrainingSession, :count)
        expect(flash[:alert]).to eq("The training session was not created. Space This field is required.")
      end
    end
  end

  describe "instructor and trainer selects", mutant_expression: "Staff::TrainingSessionsController#new" do
    let!(:zed_admin) { create(:user, :admin, name: "Zed Admin") }
    let!(:amy_staff) { create(:user, :staff, name: "Amy Staff") }
    let!(:regular) { create(:user, :regular_user, name: "Reg Ular") }
    let!(:gone) { create(:user, :staff, name: "Gone Staff", deleted: true) }

    def option_names(select_name)
      Nokogiri::HTML(response.body).css("select[name='#{select_name}'] option").map(&:text).reject(&:blank?)
    end

    it "offers staff and admins by name on the new form, never regular users or deleted staff" do
      log_in!(zed_admin)
      get new_staff_training_session_path
      names = option_names("user_id")
      expect(names).to include("Amy Staff", "Zed Admin")
      expect(names).not_to include("Reg Ular", "Gone Staff")
      expect(names.index("Amy Staff")).to be < names.index("Zed Admin")
    end

    it "offers the same trainers on the session page for an admin" do
      log_in!(zed_admin)
      get staff_training_session_path(record)
      names = option_names("changed_params[user_id]")
      expect(names).to include("Amy Staff", "Zed Admin", trainer.name)
      expect(names).not_to include("Reg Ular", "Gone Staff")
      expect(names.index("Amy Staff")).to be < names.index("Zed Admin")
    end
  end
end
