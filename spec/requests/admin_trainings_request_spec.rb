require "rails_helper"

# Chunk 12 characterization of the admin training controllers:
#   Admin::TrainingsController          (catalogue CRUD)
#   Admin::TrainingSessionsController   (list / reassign trainer / delete)
#   Admin::CertificationsController     (demotion / reinstatement / delete)
# All inherit AdminAreaController: a guest goes to the login page; regular
# users and staff are redirected to "/" with no flash by `ensure_admin`.

RSpec.describe "Admin training area",
  type: :request,
  mutant_expression: [
    "Admin::TrainingsController*",
    "Admin::TrainingSessionsController*",
    "Admin::CertificationsController*",
  ] do
  let(:admin) { create(:user, :admin) }
  let(:space) { create(:space) }
  let(:skill) { create(:skill, name: "Digital") }

  def training_params(overrides = {})
    { training: { name_en: "Laser Cutting", name_fr: "Découpe laser", skill_id: skill.id,
                  description_en: "EN desc", description_fr: "FR desc", has_badge: "1",
                  list_of_skills_en: ["", "Design", "Safety"], list_of_skills_fr: ["", "Conception", "Sécurité"],
                  space_ids: ["", space.id.to_s] }.merge(overrides) }
  end

  # ============================================================ trainings

  describe "Admin::TrainingsController" do
    let!(:training) { create(:training, name_en: "Existing EN", name_fr: "Existant FR", skill: skill) }

    describe "role matrix" do
      %i[guest regular staff].each do |role|
        it "bounces a #{role} on every action and changes nothing" do
          sign_in_as(role)
          get admin_trainings_path
          expect_admin_area_bounce(guest: role == :guest)
          get new_admin_training_path
          expect_admin_area_bounce(guest: role == :guest)
          get edit_admin_training_path(training)
          expect_admin_area_bounce(guest: role == :guest)
          expect { post admin_trainings_path, params: training_params }.not_to change(Training, :count)
          expect_admin_area_bounce(guest: role == :guest)
          patch admin_training_path(training), params: training_params(name_en: "Hacked")
          expect_admin_area_bounce(guest: role == :guest)
          expect { delete admin_training_path(training) }.not_to change(Training, :count)
          expect_admin_area_bounce(guest: role == :guest)
          expect(training.reload.name_en).to eq("Existing EN")
        end
      end
    end

    context "as admin" do
      before { log_in!(admin) }

      it "lists the trainings ordered by English name" do
        create(:training, name_en: "AAA Training", name_fr: "AAA FR")
        get admin_trainings_path
        expect(response).to have_http_status(:ok)
        expect(response.body.index("AAA Training")).to be < response.body.index("Existing EN")
      end

      it "reads each training's skill in a constant number of queries" do
        get admin_trainings_path # warm up
        few = selects_on("skills") { get admin_trainings_path }
        3.times { create(:training) }
        many = selects_on("skills") { get admin_trainings_path }

        expect(response).to have_http_status(:ok)
        expect(many.size).to eq(few.size)
      end

      it "shows each space's session and certification counts, reading them in a constant number of queries" do
        stock = lambda do |trained, in_space, sessions:, certifications:|
          trained.spaces << in_space unless trained.spaces.include?(in_space)
          sessions.times { create(:training_session, training: trained, space: in_space) }
          certifications.times do
            create(:certification, training: trained, training_session: create(:training_session, training: trained, space: in_space))
          end
        end

        other_space = create(:space, name: "Zed Space")
        stock.call(training, space, sessions: 2, certifications: 1)
        stock.call(training, other_space, sessions: 1, certifications: 0)
        get admin_trainings_path # warm up
        tables = %w[spaces training_sessions certifications]
        few = selects_on(*tables) { get admin_trainings_path }
        3.times { stock.call(create(:training), create(:space), sessions: 1, certifications: 1) }
        many = selects_on(*tables) { get admin_trainings_path }

        row = response.body[%r{<tr>\s*<td>#{skill.name}</td>\s*<td>Existing EN</td>.*?</tr>}m]
        cells = row.scan(%r{<td>(.*?)</td>}m).flatten.map { |cell| cell.gsub(/<[^>]+>/, " ").split }
        expect(cells[2]).to eq([space.name, "Zed", "Space"])
        expect(cells[3]).to eq(%w[3 1])
        expect(cells[4]).to eq(%w[1 0])
        expect(many.size).to eq(few.size)
      end

      it "renders the new and edit forms" do
        get new_admin_training_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("training[name_en]")
        get edit_admin_training_path(training)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Existing EN")
      end

      describe "space check boxes" do
        let!(:zulu) { create(:space, name: "Zulu Space") }
        let!(:alpha) { create(:space, name: "Alpha Space") }

        def space_boxes
          Nokogiri::HTML(response.body).css("input[type=checkbox][name='training[space_ids][]']").map do |box|
            label = box.document.at_css("label[for='#{box['id']}']")
            [label.text, box["value"].to_i, box["checked"].present?]
          end
        end

        def expected_boxes(checked_ids = [])
          Space.order(:name).pluck(:name, :id).map { |name, id| [name, id, checked_ids.include?(id)] }
        end

        it "lists every space by name, none ticked, on the new form" do
          get new_admin_training_path
          expect(space_boxes).to eq(expected_boxes)
          expect(space_boxes.map(&:first)).to eq(space_boxes.map(&:first).sort)
        end

        it "ticks the spaces of the training on the edit form" do
          training.spaces << zulu
          get edit_admin_training_path(training)
          expect(space_boxes).to eq(expected_boxes([zulu.id]))
        end

        it "keeps the full list with the submitted spaces ticked when a failed create re-renders the form" do
          post admin_trainings_path, params: training_params(name_en: "", space_ids: ["", alpha.id.to_s])
          expect(response).to have_http_status(:unprocessable_content)
          expect(space_boxes).to eq(expected_boxes([alpha.id]))
        end

        it "keeps the full list with the submitted spaces ticked when a failed update re-renders the form" do
          training.spaces << zulu
          patch admin_training_path(training), params: training_params(name_fr: "", space_ids: ["", alpha.id.to_s])
          expect(response).to have_http_status(:unprocessable_content)
          expect(space_boxes).to eq(expected_boxes([alpha.id]))
        end
      end

      it "answers 404 when editing an unknown training" do
        get edit_admin_training_path(0)
        expect(response).to have_http_status(:not_found)
      end

      describe "POST create", mutant_expression: "Admin::TrainingsController#create" do
        it "persists the training, stores the skill lists in one clean shape and redirects with a notice" do
          expect { post admin_trainings_path, params: training_params }.to change(Training, :count).by(1)
          expect(response).to redirect_to(admin_trainings_path)
          expect(flash[:notice]).to eq("Training added successfully!")
          t = Training.find_by!(name_en: "Laser Cutting")
          expect(t).to have_attributes(name_fr: "Découpe laser", skill_id: skill.id, has_badge: true)
          expect(t.spaces).to eq([space])
          expect(t.list_of_skills_en).to eq("Design, Safety")
          expect(t.list_of_skills_fr).to eq("Conception, Sécurité")
        end

        it "stores the same shape in both languages, dropping blanks and padding" do
          post admin_trainings_path,
               params: training_params(list_of_skills_en: ["", " Design ", "  ", "Safety"],
                                       list_of_skills_fr: ["Conception", " ", "Sécurité "])
          t = Training.find_by!(name_en: "Laser Cutting")
          expect(t.list_of_skills_en).to eq("Design, Safety")
          expect(t.list_of_skills_fr).to eq("Conception, Sécurité")
        end

        it "re-renders new with 422 and says the name is missing" do
          expect { post admin_trainings_path, params: training_params(name_en: "") }.not_to change(Training, :count)
          expect(response).to have_http_status(:unprocessable_content)
          expect(flash[:alert]).to eq("The training was not created. Name en This field is required.")
        end

        it "shows the failure alert on the rendered form only, not on the next page" do
          post admin_trainings_path, params: training_params(name_en: "")
          expect(response.body).to include("The training was not created.")
          get admin_trainings_path
          expect(response).to have_http_status(:ok)
          expect(response.body).not_to include("The training was not created.")
        end

        it "rejects a duplicate English or French name" do
          expect { post admin_trainings_path, params: training_params(name_en: "Existing EN") }.not_to change(Training, :count)
          expect(response).to have_http_status(:unprocessable_content)
          expect { post admin_trainings_path, params: training_params(name_fr: "Existant FR") }.not_to change(Training, :count)
          expect(response).to have_http_status(:unprocessable_content)
        end

        it "stores nil skill lists when the params are absent" do
          params = training_params
          params[:training].delete(:list_of_skills_en)
          params[:training].delete(:list_of_skills_fr)
          post admin_trainings_path, params: params
          t = Training.find_by!(name_en: "Laser Cutting")
          expect(t.list_of_skills_en).to be_nil
          expect(t.list_of_skills_fr).to be_nil
        end

        it "answers 400 and stores nothing when a skill list is not an array" do
          expect { post admin_trainings_path, params: training_params(list_of_skills_en: "Design,Safety") }
            .not_to change(Training, :count)
          expect(response).to have_http_status(:bad_request)
        end

        it "ignores a training_level parameter, which is not an attribute of a training" do
          expect { post admin_trainings_path, params: training_params(training_level: "Beginner") }
            .to change(Training, :count).by(1)
          expect(response).to redirect_to(admin_trainings_path)
        end

        it "refuses a request without the training key like any missing parameter" do
          post admin_trainings_path, params: {}
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to include("The form is missing required information (training)")
        end
      end

      describe "PATCH update", mutant_expression: "Admin::TrainingsController#update" do
        it "updates the training and redirects with a notice" do
          patch admin_training_path(training), params: training_params(name_en: "Renamed EN", name_fr: "Renommé")
          expect(response).to redirect_to(admin_trainings_path)
          expect(flash[:notice]).to eq("Training updated successfully")
          expect(training.reload).to have_attributes(name_en: "Renamed EN", name_fr: "Renommé", has_badge: true)
          expect(training.spaces).to eq([space])
        end

        it "rewrites a skill list that was stored with padding and a leading blank, and preselects its names in the form" do
          training.update_columns(list_of_skills_en: ",Design, Safety", list_of_skills_fr: ", Conception,   Sécurité")
          get edit_admin_training_path(training)
          doc = Nokogiri::HTML(response.body)
          selected = ->(id) { doc.css("##{id} option[selected]").map { |o| o.text } }
          expect(selected.call("training_list_of_skills_en")).to eq(%w[Design Safety])
          expect(selected.call("training_list_of_skills_fr")).to eq(%w[Conception Sécurité])
          patch admin_training_path(training), params: training_params(list_of_skills_en: ["", " Design ", "Safety"])
          expect(training.reload).to have_attributes(list_of_skills_en: "Design, Safety", list_of_skills_fr: "Conception, Sécurité")
        end

        it "replaces the spaces" do
          training.spaces << space
          other = create(:space)
          patch admin_training_path(training), params: training_params(space_ids: ["", other.id.to_s])
          expect(training.reload.spaces).to eq([other])
        end

        it "re-renders edit with 422 and says what is invalid" do
          patch admin_training_path(training), params: training_params(name_fr: "")
          expect(response).to have_http_status(:unprocessable_content)
          expect(flash[:alert]).to eq("The training was not updated. Name fr This field is required.")
          expect(training.reload.name_en).to eq("Existing EN")
        end

        it "shows the failure alert on the rendered form only, not on the next page" do
          patch admin_training_path(training), params: training_params(name_fr: "")
          expect(response.body).to include("The training was not updated.")
          get admin_trainings_path
          expect(response).to have_http_status(:ok)
          expect(response.body).not_to include("The training was not updated.")
        end

        it "stores the skill lists without blanks or padding" do
          patch admin_training_path(training), params: training_params
          expect(training.reload).to have_attributes(list_of_skills_en: "Design, Safety", list_of_skills_fr: "Conception, Sécurité")
        end

        it "leaves the stored skill lists alone when the request has no skill keys, and clears them for an empty selection" do
          training.update!(list_of_skills_en: "A,B", list_of_skills_fr: "C")
          params = training_params(name_en: "Renamed EN")
          params[:training].delete(:list_of_skills_en)
          params[:training].delete(:list_of_skills_fr)
          patch admin_training_path(training), params: params
          expect(training.reload).to have_attributes(name_en: "Renamed EN", list_of_skills_en: "A, B", list_of_skills_fr: "C")
          patch admin_training_path(training), params: training_params(list_of_skills_en: [""], list_of_skills_fr: [""])
          expect(training.reload).to have_attributes(list_of_skills_en: "", list_of_skills_fr: "")
        end

        it "treats a null skill list like an absent one" do
          training.update!(list_of_skills_en: "A,B", list_of_skills_fr: "C")
          patch admin_training_path(training),
                params: { training: { name_en: "Renamed EN", list_of_skills_en: nil, list_of_skills_fr: nil } }.to_json,
                headers: { "CONTENT_TYPE" => "application/json" }
          expect(response).to redirect_to(admin_trainings_path)
          expect(training.reload).to have_attributes(name_en: "Renamed EN", list_of_skills_en: "A, B", list_of_skills_fr: "C")
        end

        it "answers 400 and changes nothing when a skill list is not an array or training is not a hash" do
          patch admin_training_path(training), params: training_params(name_en: "Renamed EN", list_of_skills_fr: "x")
          expect(response).to have_http_status(:bad_request)
          patch admin_training_path(training), params: { training: "x" }
          expect(response).to have_http_status(:bad_request)
          expect(training.reload.name_en).to eq("Existing EN")
        end

        it "answers 404 for an unknown training" do
          patch admin_training_path(0), params: training_params
          expect(response).to have_http_status(:not_found)
        end
      end

      describe "DELETE destroy", mutant_expression: "Admin::TrainingsController#destroy" do
        it "deletes the training and redirects with a notice" do
          expect { delete admin_training_path(training) }.to change(Training, :count).by(-1)
          expect(response).to redirect_to(admin_trainings_path)
          expect(flash[:notice]).to eq("Training removed successfully")
        end

        it "is refused while a session holds certifications, keeping the training, sessions and certifications" do
          session_record = create(:training_session, training: training)
          cert = create(:certification, training_session: session_record, training: training)
          expect { delete admin_training_path(training) }
            .not_to change { [Training.count, TrainingSession.count] }
          expect(Certification.unscoped.exists?(cert.id)).to be(true)
          expect(flash[:alert]).to start_with("The training was not deleted.")
          expect(response).to redirect_to(admin_trainings_path)
        end

        it "is refused while a proficient project uses it" do
          create(:proficient_project, training: training)
          expect { delete admin_training_path(training) }.not_to change(Training, :count)
          expect(flash[:alert]).to include("This training has sessions or projects and cannot be deleted.")
        end

        it "cascades to its learning modules and their tracks when it has no sessions or projects" do
          lm = create(:learning_module, training: training)
          create(:learning_module_track, learning_module: lm)
          expect { delete admin_training_path(training) }
            .to change(LearningModule, :count).by(-1)
            .and change(LearningModuleTrack, :count).by(-1)
        end

        it "answers 404 for an unknown training" do
          delete admin_training_path(0)
          expect(response).to have_http_status(:not_found)
        end
      end

      # the skill_search / add_skill / skills routes were removed and the resource has no show route.
      %w[skill_search add_skill skills].each do |name|
        it "/admin/trainings/#{name} answers 404 (no route of its own)" do
          get "/admin/trainings/#{name}"
          expect(response).to have_http_status(:not_found)
          expect(error_text).to include("No route matches")
        end
      end

      it "GET /admin/trainings/:id answers 404 (no show action)" do
        get admin_training_path(training)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # ====================================================== training sessions

  describe "Admin::TrainingSessionsController" do
    # `admin_training_session_path` is the PATCH-only /:id/update route, so destroy uses the plain REST path
    def session_path(record)
      "/admin/training_sessions/#{record.id}"
    end

    def listed_ids
      response.body.scan(%r{/staff/training_sessions/(\d+)"}).flatten.map(&:to_i).uniq
    end

    let(:trainer) { create(:user, :staff) }
    let!(:session_record) { create(:training_session, user: trainer, level: "Beginner") }

    describe "role matrix" do
      %i[guest regular staff].each do |role|
        it "bounces a #{role} and changes nothing" do
          sign_in_as(role)
          get admin_training_sessions_path
          expect_admin_area_bounce(guest: role == :guest)
          patch admin_training_session_path(session_record), params: { training_session: { user_id: create(:user, :staff).id } }
          expect_admin_area_bounce(guest: role == :guest)
          expect { delete session_path(session_record) }.not_to change(TrainingSession, :count)
          expect_admin_area_bounce(guest: role == :guest)
          expect(session_record.reload.user).to eq(trainer)
        end
      end
    end

    context "as admin" do
      before { log_in!(admin) }

      it "changes the trainer of an open session" do
        new_trainer = create(:user, :staff)
        patch admin_training_session_path(session_record), params: { training_session: { user_id: new_trainer.id } }
        expect(flash[:notice]).to eq("Updated Successfully")
        expect(session_record.reload.user).to eq(new_trainer)
      end

      it "refuses to change the trainer of a session that awarded certifications" do
        awarded = create(:training_session_with_certifications, user: trainer)
        patch admin_training_session_path(awarded), params: { training_session: { user_id: create(:user, :staff).id } }
        expect(flash[:alert]).to include("cannot be changed once the session has awarded")
        expect(awarded.reload.user).to eq(trainer)
      end

      describe "GET index", mutant_expression: "Admin::TrainingSessionsController#index" do
        it "lists the sessions of the last 30 days by default" do
          old = create(:training_session, user: trainer)
          old.update_columns(created_at: 40.days.ago)
          get admin_training_sessions_path
          expect(response).to have_http_status(:ok)
          expect(listed_ids).to eq([session_record.id])
        end

        it "reads the training, trainer, certifications and users of the sessions in a constant number of queries" do
          tables = %w[trainings certifications users training_sessions_users]
          2.times { create(:training_session, user: trainer, users: [create(:user, :regular_user)]) }
          get admin_training_sessions_path # warm up
          few = selects_on(*tables) { get admin_training_sessions_path }
          3.times do
            seshs = create(:training_session, user: create(:user, :staff), users: [create(:user, :regular_user)])
            create(:certification, training_session: seshs, training: seshs.training)
          end
          many = selects_on(*tables) { get admin_training_sessions_path }

          expect(listed_ids.size).to eq(6)
          expect(many.size).to eq(few.size)
        end

        it "reads the oldest session date once to offer the years, however the list is filtered" do
          oldest = []
          sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
            oldest << payload[:sql] if payload[:sql].match?(/MIN\("training_sessions"\."created_at"\)/)
          end
          get admin_training_sessions_path(date_range: Date.current.year.to_s)
          ActiveSupport::Notifications.unsubscribe(sub)

          expect(response).to have_http_status(:ok)
          expect(oldest.size).to eq(1)
        end

        it "widens the window with date_range=1_year" do
          old = create(:training_session, user: trainer)
          old.update_columns(created_at: 40.days.ago)
          get admin_training_sessions_path(date_range: "1_year")
          expect(listed_ids).to match_array([session_record.id, old.id])
        end

        it "widens the window with date_range=90_days, and lists every session with date_range=all" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            sixty = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: 60.days.ago) }
            old = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: 3.years.ago) }
            get admin_training_sessions_path(date_range: "90_days")
            expect(listed_ids).to match_array([session_record.id, sixty.id])
            get admin_training_sessions_path(date_range: "all")
            expect(listed_ids).to match_array([session_record.id, sixty.id, old.id])
          end
        end

        it "lists the sessions of a year chosen from the year presets" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            in_2023 = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: Time.zone.local(2023, 7, 1, 12)) }
            in_2022 = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: Time.zone.local(2022, 7, 1, 12)) }
            get admin_training_sessions_path(date_range: "2023")
            expect(listed_ids).to eq([in_2023.id])
            get admin_training_sessions_path(date_range: "2022")
            expect(listed_ids).to eq([in_2022.id])
          end
        end

        it "takes a year preset as the whole year in the app time zone" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            at = ->(time) { create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: time) } }
            new_years_eve_before = at.call(Time.zone.local(2022, 12, 31, 21, 0))
            first_minute = at.call(Time.zone.local(2023, 1, 1, 0, 0))
            new_years_eve = at.call(Time.zone.local(2023, 12, 31, 12, 0))
            last_minute = at.call(Time.zone.local(2023, 12, 31, 23, 59))

            get admin_training_sessions_path(date_range: "2023")

            expect(listed_ids).to match_array([first_minute.id, new_years_eve.id, last_minute.id])
            expect(listed_ids).not_to include(new_years_eve_before.id)
          end
        end

        it "lists every session for a date range it does not know, such as a year before the first session" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            old = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: Time.zone.local(2019, 7, 1, 12)) }
            get admin_training_sessions_path(date_range: "2018")
            expect(listed_ids).to match_array([session_record.id, old.id])
          end
        end

        def date_range_options
          Nokogiri::HTML(response.body).css("select#date_range option").map { |o| o["value"] }
        end

        it "offers the recent ranges, every year from the first year with sessions to the current one, newest first, then all" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: Time.zone.local(2017, 3, 1, 12)) }
            get admin_training_sessions_path
            expect(date_range_options).to eq(%w[30_days 90_days 1_year] + (2017..2026).map(&:to_s).reverse + %w[all])
          end
        end

        it "offers only the current year when there are no sessions" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            session_record.destroy!
            get admin_training_sessions_path
            expect(date_range_options).to eq(%w[30_days 90_days 1_year 2026 all])
          end
        end

        it "takes a year before 2020 as the whole year in the app time zone" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            at = ->(time) { create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: time) } }
            eve_before = at.call(Time.zone.local(2016, 12, 31, 21, 0))
            first_minute = at.call(Time.zone.local(2017, 1, 1, 0, 0))
            last_evening = at.call(Time.zone.local(2017, 12, 31, 23, 30))

            get admin_training_sessions_path(date_range: "2017")

            expect(listed_ids).to match_array([first_minute.id, last_evening.id])
            expect(listed_ids).not_to include(eve_before.id)
          end
        end

        it "filters by any offered year" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            in_2025 = create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: Time.zone.local(2025, 7, 1, 12)) }
            get admin_training_sessions_path
            expect(date_range_options).to eq(%w[30_days 90_days 1_year 2026 2025 all])

            get admin_training_sessions_path(date_range: "2025")
            expect(listed_ids).to eq([in_2025.id])
            get admin_training_sessions_path(date_range: "2026")
            expect(listed_ids).to eq([session_record.id])
          end
        end

        it "lists sessions of several trainings and trainers newest-updated first, also with filters combined" do
          other_trainer = create(:user, :staff)
          other_training = create(:training)
          older = create(:training_session, user: other_trainer, training: other_training, updated_at: 3.days.ago)
          newer = create(:training_session, user: trainer, training: other_training, updated_at: 1.day.ago)
          session_record.update!(updated_at: 2.days.ago)
          get admin_training_sessions_path
          expect(listed_ids).to eq([newer.id, session_record.id, older.id])
          expect(response.body).to include(other_training.localized_name, other_trainer.name)

          create(:certification, training_session: newer, training: newer.training)
          get admin_training_sessions_path(training: other_training.id, status: "not_completed",
                                           start_date: 10.days.ago.to_date.to_s, end_date: Date.current.to_s)
          expect(listed_ids).to eq([older.id])
          get admin_training_sessions_path(trainers: trainer.id, status: "completed")
          expect(listed_ids).to eq([newer.id])
        end

        it "filters by training, trainer and status" do
          other = create(:training_session, user: create(:user, :staff))
          get admin_training_sessions_path(training: session_record.training_id)
          expect(listed_ids).to eq([session_record.id])
          get admin_training_sessions_path(trainers: other.user_id)
          expect(listed_ids).to eq([other.id])
          create(:certification, training_session: other, training: other.training)
          get admin_training_sessions_path(status: "completed")
          expect(listed_ids).to eq([other.id])
          get admin_training_sessions_path(status: "not_completed")
          expect(listed_ids).to eq([session_record.id])
        end

        def trainer_options
          Nokogiri::HTML(response.body).css("select#trainers option").map { |option| [option.text, option["value"]] }
        end

        it "offers every trainer who ran a session in the trainer filter, by name, and keeps the picked one selected" do
          later = create(:user, :staff, name: "Zed Trainer")
          create(:training_session, user: later)
          create(:user, :staff, name: "Never Trained")
          trainer.update!(name: "Ada Trainer")
          get admin_training_sessions_path(trainers: later.id)
          expect(trainer_options).to eq([["All", ""], ["Ada Trainer", trainer.id.to_s], ["Zed Trainer", later.id.to_s]])
          expect(Nokogiri::HTML(response.body).at_css("select#trainers option[selected]")["value"]).to eq(later.id.to_s)
        end

        it "offers trainers with deleted accounts in the trainer filter, marked as deleted in the page language" do
          gone = create(:user, :staff, name: "Gone Trainer")
          create(:training_session, user: gone)
          User.delete_account!(gone, actor: admin)
          get admin_training_sessions_path
          expect(trainer_options).to include(["Gone Trainer (Deleted)", gone.id.to_s], [trainer.name, trainer.id.to_s])
          get admin_training_sessions_path(locale: "fr")
          expect(trainer_options).to include(["Gone Trainer (Supprimé)", gone.id.to_s])
        end

        it "does not offer deleted accounts that never ran a session" do
          never = create(:user, :staff, name: "Never Trained")
          User.delete_account!(never, actor: admin)
          get admin_training_sessions_path
          expect(trainer_options.map(&:last)).to contain_exactly("", trainer.id.to_s)
        end

        it "lists the sessions of a trainer whose account is deleted when filtered by them" do
          gone = create(:user, :staff, name: "Gone Trainer")
          gone_session = create(:training_session, user: gone)
          User.delete_account!(gone, actor: admin)
          get admin_training_sessions_path(trainers: gone.id)
          expect(response).to have_http_status(:ok)
          expect(listed_ids).to eq([gone_session.id])
          expect(response.body).to include("Gone Trainer")
        end

        it "filters by course name" do
          course = CourseName.create!(name: "Pinned course")
          other = create(:training_session, user: create(:user, :staff))
          other.update_columns(course_name_id: course.id)
          get admin_training_sessions_path(course_names: course.id)
          expect(listed_ids).to eq([other.id])
        end

        it "filters by a picked start and end date, and needs both" do
          old = create(:training_session, user: trainer)
          old.update_columns(created_at: 10.days.ago)
          get admin_training_sessions_path(start_date: 12.days.ago.to_date.to_s, end_date: 8.days.ago.to_date.to_s)
          expect(listed_ids).to eq([old.id])
          get admin_training_sessions_path(start_date: 12.days.ago.to_date.to_s)
          expect(listed_ids).to match_array([old.id, session_record.id])
        end

        it "takes the picked first and last days as whole days in the app time zone" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            at = ->(time) { create(:training_session, user: trainer).tap { |s| s.update_columns(created_at: time) } }
            before_first = at.call(Time.zone.local(2026, 6, 9, 21, 0))
            first_morning = at.call(Time.zone.local(2026, 6, 10, 0, 30))
            late_last = at.call(Time.zone.local(2026, 6, 12, 23, 30))
            after_last = at.call(Time.zone.local(2026, 6, 13, 0, 30))

            get admin_training_sessions_path(start_date: "2026-06-10", end_date: "2026-06-12")

            expect(listed_ids).to match_array([first_morning.id, late_last.id])
            expect(listed_ids).not_to include(before_first.id, after_last.id)
          end
        end

        it "refuses a picked day it cannot read with a message, and keeps the page without limiting it to picked days" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            get admin_training_sessions_path(start_date: "not-a-date", end_date: "2026-06-12")
            expect(response).to have_http_status(:ok)
            expect(response.body).to include("The start and end dates could not be used")
            expect(listed_ids).to eq([session_record.id])
            expect(response.body).to include('value="not-a-date"')

            get admin_training_sessions_path(start_date: "2026-06-10", end_date: "2026-02-30", locale: "fr")
            expect(response).to have_http_status(:ok)
            expect(response.body).to include("Les dates de début et de fin ne peuvent pas être utilisées")
            expect(listed_ids).to eq([session_record.id])
          end
        end

        it "refuses a picked day out of range, or an end before the start, with the same message and page" do
          travel_to Time.zone.local(2026, 6, 20, 12) do
            [%w[275000-01-01 2026-06-12], %w[2026-06-10 99999999-01-01], %w[2026-06-12 2026-06-10]].each do |first, last|
              get admin_training_sessions_path(start_date: first, end_date: last)
              expect(response).to have_http_status(:ok)
              expect(response.body).to include("The start and end dates could not be used")
              expect(listed_ids).to eq([session_record.id])
            end
          end
        end
      end

      describe "GET index filters and paging", mutant_expression: "Admin::TrainingSessionsController#index" do
        def select_texts(id)
          Nokogiri::HTML(response.body).css("select##{id} option").map(&:text)
        end

        it "treats an empty date range like none: the last 30 days" do
          create(:training_session, user: trainer, created_at: 40.days.ago)
          get admin_training_sessions_path(date_range: "")
          expect(listed_ids).to eq([session_record.id])
        end

        it "lists 20 sessions a page and the rest on the next page" do
          create_list(:training_session, 20, user: trainer)
          get admin_training_sessions_path
          first_page = listed_ids
          expect(first_page.size).to eq(20)
          get admin_training_sessions_path(page: 2)
          expect(listed_ids.size).to eq(1)
          expect(listed_ids).not_to include(*first_page)
        end

        it "offers the course names in name order" do
          %w[Zeta Alpha Mid].each { |name| CourseName.create!(name: name) }
          get admin_training_sessions_path
          expect(select_texts("course_names").reject(&:blank?).reject { |t| t == "All" }).to eq(%w[Alpha Mid Zeta])
        end

        it "offers each trainer once however many sessions they ran, by name" do
          second = create(:user, :staff, name: "Aaa Trainer")
          create(:training_session, user: second)
          create(:training_session, user: second)
          create(:training_session, user: trainer)
          get admin_training_sessions_path
          options = select_texts("trainers")
          expect(options.count(trainer.name)).to eq(1)
          expect(options.count("Aaa Trainer")).to eq(1)
          expect(options.index("Aaa Trainer")).to be < options.index(trainer.name)
        end

        it "limits to picked days only when both days are given, also as empty fields" do
          old = create(:training_session, user: trainer, created_at: 10.days.ago)
          day = 10.days.ago.to_date.to_s
          [{ start_date: day }, { end_date: day }, { start_date: day, end_date: "" }, { start_date: "", end_date: day },
           { start_date: "", end_date: "" }].each do |days|
            get admin_training_sessions_path(days.merge(date_range: "all"))
            expect(listed_ids).to match_array([old.id, session_record.id])
            expect(response.body).not_to include("The start and end dates could not be used")
          end
        end

        it "shows the unusable-days message on that page only" do
          get admin_training_sessions_path(start_date: "not-a-date", end_date: "2026-06-12")
          expect(response.body).to include("The start and end dates could not be used")
          get admin_training_sessions_path
          expect(response.body).not_to include("The start and end dates could not be used")
        end
      end

      describe "PATCH update", mutant_expression: "Admin::TrainingSessionsController#update" do
        it "reassigns the trainer and redirects back with a notice" do
          new_trainer = create(:user, :staff)
          patch admin_training_session_path(session_record),
                params: { training_session: { user_id: new_trainer.id } },
                headers: { "HTTP_REFERER" => admin_training_sessions_url }
          expect(response).to redirect_to(admin_training_sessions_url)
          expect(flash[:notice]).to eq("Updated Successfully")
          expect(session_record.reload.user).to eq(new_trainer)
        end

        it "rejects a trainer who is not staff (alert, unchanged)" do
          patch admin_training_session_path(session_record), params: { training_session: { user_id: create(:user, :regular_user).id } }
          expect(flash[:alert]).to eq("The training session was not updated. User must be staff")
          expect(session_record.reload.user).to eq(trainer)
        end

        it "ignores blank values and unpermitted attributes (level)" do
          patch admin_training_session_path(session_record), params: { training_session: { user_id: "", level: "Advanced" } }
          expect(flash[:notice]).to eq("Updated Successfully")
          expect(session_record.reload.level).to eq("Beginner")
          expect(session_record.user).to eq(trainer)
        end

        it "redirects to root with the ParameterMissing message when training_session is absent" do
          patch admin_training_session_path(session_record)
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to include("training_session")
        end

        it "answers 404 for an unknown session" do
          patch admin_training_session_path(0), params: { training_session: { user_id: trainer.id } }
          expect(response).to have_http_status(:not_found)
        end
      end

      describe "DELETE destroy", mutant_expression: "Admin::TrainingSessionsController#destroy" do
        it "keeps a session that has certifications, with the certifications, and says why" do
          cert = create(:certification, training_session: session_record, training: session_record.training)
          expect { delete session_path(session_record) }
            .not_to change { [TrainingSession.count, Certification.unscoped.count] }
          expect(Certification.unscoped.exists?(cert.id)).to be(true)
          expect(flash[:alert]).to start_with("The training session was not deleted.")
        end

        it "keeps a session that has exams" do
          create(:exam, training_session: session_record)
          expect { delete session_path(session_record) }
            .not_to change { [TrainingSession.count, Exam.count] }
          expect(flash[:alert]).to include("exams")
        end

        it "deletes a session without certifications or exams, redirecting back with a notice" do
          expect { delete session_path(session_record) }
            .to change(TrainingSession, :count).by(-1)
          expect(flash[:notice]).to eq("Deleted Successfully")
          expect(response).to redirect_to(root_path)
        end
      end

      # only index, update and destroy are routed; the nested "index" route that
      # shadowed /new and /:id was removed.
      it "has no new/edit/create/show routes (404)" do
        get "/admin/training_sessions/new"
        expect(response).to have_http_status(:not_found)
        get "/admin/training_sessions/#{session_record.id}/edit"
        expect(response).to have_http_status(:not_found)
        post "/admin/training_sessions"
        expect(response).to have_http_status(:not_found)
        get session_path(session_record)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # ============================================================ certifications

  describe "Admin::CertificationsController" do
    let(:student) { create(:user, :regular_user) }
    let(:training) { create(:training, name_en: "Soldering EN", name_fr: "Soudure FR") }
    let(:session_record) { create(:training_session, training: training, level: "Beginner") }
    let!(:cert) { create(:certification, user: student, training_session: session_record, training: training) }

    describe "role matrix" do
      %i[guest regular staff].each do |role|
        it "bounces a #{role} and changes nothing" do
          sign_in_as(role)
          get admin_certification_path(cert)
          expect_admin_area_bounce(guest: role == :guest)
          get demotions_admin_certifications_path
          expect_admin_area_bounce(guest: role == :guest)
          patch admin_certification_path(cert), params: { certification: { active: "false", demotion_reason: "x" } }
          expect_admin_area_bounce(guest: role == :guest)
          expect { delete admin_certification_path(cert) }.not_to change { Certification.unscoped.count }
          expect(cert.reload.active).to be(true)
          expect(student.reload.flagged).not_to be(true)
        end
      end
    end

    context "as admin" do
      before { log_in!(admin) }

      # N+1 pinned
      it "shows a certification with its earner" do
        get admin_certification_path(cert)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(student.name)
      end

      describe "PATCH update (demote)", mutant_expression: "Admin::CertificationsController#update" do
        let(:demote) { { certification: { active: "false", demotion_reason: "Unsafe use" } } }

        it "deactivates, records the staff and reason, flags the user and redirects to the user's page" do
          patch admin_certification_path(cert), params: demote
          expect(response).to redirect_to(user_path(student.username))
          expect(flash[:notice]).to eq("Action completed.")
          cert = Certification.unscoped.find(self.cert.id)
          expect(cert).to have_attributes(active: false, demotion_reason: "Unsafe use", demotion_staff_id: admin.id)
          student.reload
          expect(student.flagged).to be(true)
          expect(student.flag_message).to eq("; This user was demoted in 'Soldering EN' because 'Unsafe use'")
        end

        it "is no longer returned by the active default scope" do
          patch admin_certification_path(cert), params: demote
          expect(student.certifications.reload).to be_empty
          expect(Certification.inactive.pluck(:id)).to eq([cert.id])
        end

        it "appends a second demotion to the existing flag message" do
          welding = create(:training, name_en: "Welding EN")
          other = create(:certification, user: student, training_session: create(:training_session, training: welding), training: welding)
          patch admin_certification_path(cert), params: demote
          patch admin_certification_path(other), params: { certification: { active: "false", demotion_reason: "Again" } }
          expect(student.reload.flag_message).to eq(
            "; This user was demoted in 'Soldering EN' because 'Unsafe use'; This user was demoted in 'Welding EN' because 'Again'"
          )
        end

        it "reinstates: removes this demotion from the message and clears the flag when it was the only one" do
          patch admin_certification_path(cert), params: demote
          patch admin_certification_path(cert), params: { certification: { active: "true" } }
          expect(response).to redirect_to(demotions_admin_certifications_path)
          expect(Certification.find(cert.id).active).to be(true)
          student.reload
          expect(student.flag_message).to eq("")
          expect(student.flagged).to be(false)
        end

        it "answers 404 for an unknown certification" do
          patch admin_certification_path(0), params: demote
          expect(response).to have_http_status(:not_found)
        end

        it "redirects with ParameterMissing when certification params are absent" do
          patch admin_certification_path(cert)
          expect(response).to redirect_to(root_path)
        end
      end

      describe "DELETE destroy", mutant_expression: "Admin::CertificationsController#destroy" do
        it "deletes the certification permanently (also an inactive one)" do
          expect { delete admin_certification_path(cert) }.to change { Certification.unscoped.count }.by(-1)
          expect(response).to redirect_to(demotions_admin_certifications_path)
          expect(flash[:notice]).to eq("Certification deleted. This action can't be undone")
        end

        # deleting a demoted certification leaves the user flagged with the demotion message
        it "leaves the user flag behind when a demoted certification is deleted" do
          patch admin_certification_path(cert), params: { certification: { active: "false", demotion_reason: "Unsafe" } }
          delete admin_certification_path(cert)
          expect(student.reload.flagged).to be(true)
          expect(student.flag_message).to include("Unsafe")
        end
      end

      describe "GET demotions", mutant_expression: "Admin::CertificationsController#demotions" do
        before do
          patch admin_certification_path(cert), params: { certification: { active: "false", demotion_reason: "Unsafe use" } }
        end

        it "lists inactive certifications" do
          create(:certification, user: create(:user, :regular_user))
          get demotions_admin_certifications_path
          expect(response).to have_http_status(:ok)
          expect(response.body).to include("Unsafe use")
        end

        it "filters by search (reason, user name, training name)" do
          get demotions_admin_certifications_path(search: "unsafe")
          expect(response.body).to include("Unsafe use")
          get demotions_admin_certifications_path(search: "zzzz-nothing")
          expect(response.body).not_to include("Unsafe use")
        end

        it "answers a js response for format js" do
          get demotions_admin_certifications_path(format: :js), xhr: true
          expect(response).to have_http_status(:ok)
        end
      end

      describe "GET open_modal", mutant_expression: "Admin::CertificationsController#open_modal" do
        it "renders the modal JS for a certification" do
          get open_modal_admin_certifications_path(id: cert.id, format: :js), xhr: true
          expect(response).to have_http_status(:ok)
          expect(response.body).to include("cert-modal")
        end

        it "answers 404 for an unknown id" do
          get open_modal_admin_certifications_path(id: 0, format: :js), xhr: true
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end
end
