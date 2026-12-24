# frozen_string_literal: true

require "rails_helper"

# An alert that names two problems at once: each ends as a sentence (ErrorSentences).
RSpec.describe "Alerts naming several problems", type: :request do
  describe "a form's lead sentence followed by the problems" do
    let(:tier) { create(:membership_tier) }

    it "names both missing titles of a membership tier" do
      sign_in_as(:admin)

      patch admin_membership_path(tier), params: { membership_tier: { title_en: "", title_fr: "" } }

      expect(flash[:alert]).to eq("Title en This field is required. Title fr This field is required.")
    end

    it "names them in French after a lead sentence" do
      sign_in_as(:admin)

      post faqs_path, params: { faq: { title_en: "", title_fr: "Titre", body_en: "", body_fr: "Texte" }, locale: "fr" }

      expect(flash[:alert]).to eq("L'entrée de la FAQ n'a pas été créée. Title en Ce champ est requis. Body en Ce " \
      "champ est requis.")
    end
  end

  it "names both problems of a coupon code" do
    sign_in_as(:admin)

    post coupon_codes_path, params: { coupon_code: { code: "", dollar_cost: 0, cc_cost: 5 } }

    expect(flash[:alert]).to eq("Code This field is required. Dollar cost must be greater than 0.")
  end

  it "names both faults of a refused key certification file" do
    owner = sign_in_as(:staff)
    certification = create(:key_certification, user_id: owner.id)
    png = fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png")
    cap = KeyCertification::DOCUMENT_MAX_SIZE
    allow_any_instance_of(ActiveStorage::Blob).to receive(:byte_size).and_return(cap + 1)

    patch key_certification_path(certification), params: { "pdf_file_1" => png }

    expect(flash[:alert]).to eq("The Whmis file must be a PDF file. Delete it, then upload a PDF file instead. Pdf " \
      "file 1 test.png is too large (maximum is 200 MB).")
  end

  it "names both problems of a volunteer task" do
    space = create(:space)
    sign_in_as(:staff, space: space)

    post volunteer_tasks_path, params: { volunteer_task: { title: "", description: "d", space_id: space.id,
                                                           status: "open", category: "Events", joins: 1,
                                                           cc: -1, hours: 1 } }

    expect(flash[:alert]).to eq("Title This field is required. Cc must be greater than or equal to 0.")
  end

  it "names both problems of a locker rental update" do
    rental = create(:locker_rental)
    rental.update_columns(requested_as: "student", course_name_id: CourseName.take&.id)
    sign_in_as(:admin)

    patch locker_rental_path(rental), params: { locker_rental: { notes: "note" } }

    expect(flash[:alert]).to eq("Failed to update locker rental. Course name This field is required. Section name " \
      "This field is required. Team name This field is required.")
  end

  it "names both problems of a locker in a bulk update" do
    lockers = [create(:locker, specifier: "1"), create(:locker, specifier: "2")]
    sign_in_as(:admin)

    patch bulk_edit_lockers_path, params: { id: [lockers.last.id], locker: { specifier: "1", locker_size_id: "" } }

    expect(flash[:alert]).to eq("Some lockers were not updated. 2: Locker size must exist. Specifier has already " \
      "been taken. Locker size This field is required.")
  end

  it "answers both problems of a locker over JSON in error, beside the field errors" do
    lockers = [create(:locker, specifier: "1"), create(:locker, specifier: "2")]
    sign_in_as(:admin)

    patch locker_path(lockers.last), params: { locker: { specifier: "1", locker_size_id: "" } }, as: :json

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.keys).to match_array(%w[error locker_size specifier])
    expect(response.parsed_body["error"]).to eq(
      "The locker could not be saved: Locker size must exist. Specifier has already been taken. " \
      "Locker size This field is required."
    )
  end

  it "names both problems of an edited room booking" do
    %i[pending approved rejected].each { |status| create(:booking_status, status) }
    admin = sign_in_as(:admin)
    booking = create(:sub_space_booking, user: admin, start_time: 2.days.from_now, end_time: 2.days.from_now + 1.hour)

    patch sub_space_booking_update_path(booking.id), params: { sub_space_booking: { name: "", description: "" } }

    expect(flash[:alert]).to eq("Name This field is required. Description This field is required.")
  end

  it "names both kinds of history that keep a space" do
    space = create(:space)
    admin = sign_in_as(:admin)
    create(:training_session, user: admin, space: space)
    create(:volunteer_task, space: space)

    delete admin_space_destroy_path(space_id: space.id), params: { id: space.id, admin_input: space.name.upcase }

    expect(flash[:alert]).to eq("Cannot delete record because dependent training sessions exist. " \
                                "Cannot delete record because dependent volunteer tasks exist.")
  end

  it "names both problems of an event that cannot be published" do
    admin = sign_in_as(:admin)
    event = create(:event, :draft, created_by: admin)
    event.update_columns(event_type: "training", training_id: nil, end_time: event.start_time - 1.hour)

    patch publish_admin_event_path(event)

    expect(flash[:alert]).to eq("Failed to publish event: Training This field is required. Start time must be before " \
      "the end time.")
  end

  it "names both problems of each event a range publish is refused for" do
    admin = sign_in_as(:admin)
    start = Time.zone.local(2026, 11, 10, 12)
    event = create(:event, :draft, title: "Demo", created_by: admin, start_time: start, end_time: start + 1.hour)
    event.update_columns(event_type: "training", training_id: nil, end_time: start - 1.hour)

    patch publish_admin_events_path, params: { space_id: event.space_id, view_start_date: "2026-11-09",
                                               view_end_date: "2026-11-15" }

    expect(flash[:alert]).to eq(
      "1 event(s) could not be published, so none of the drafts were published: " \
      "Demo (Training This field is required. Start time must be before the end time.)"
    )
  end

  it "names every cause of a refused project proposal" do
    files = [Rack::Test::UploadedFile.new(StringIO.new("MZ#{"\x90" * 126}".b), "application/x-msdownload", true,
                                          original_filename: "run.exe")]
    proposal = { title: "New Idea", description: "d", username: "Ann", email: "ann@example.com", client: "ACME",
                 client_type: "Individual / Individuel", client_interest: "Low", client_background: "none",
                 supervisor_background: "none", equipments: "n/a", project_cost: 10, project_type: "zzz" }

    images = [Rack::Test::UploadedFile.new(StringIO.new("not an image"), "image/png", true, original_filename: "a.png")]

    post project_proposals_path, params: { files: files, images: images, project_proposal: proposal }

    expect(flash[:alert]).to eq("The project proposal was not saved because the type or size of these files is not " \
      "allowed: run.exe. Photos could not be read as images.")
  end

  it "names each trainee who was not certified" do
    space = create(:space)
    trainer = sign_in_as(:staff, space: space)
    session = create(:training_session, user: trainer, space: space, level: "Beginner")
    %w[ada bob].each { |name| session.users << create(:user, username: name) }
    # The database only holds levels the form offers, so the certifications are built with another one.
    allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
      original.call(**attributes.merge(level: "Expert"))
    end

    post certify_trainees_staff_training_session_path(session)

    expect(flash[:alert]).to eq("No one was certified. ada: A level is required. bob: A level is required.")
  end

  it "names the trainees who were not certified by username, however they were enrolled" do
    space = create(:space)
    trainer = sign_in_as(:staff, space: space)
    session = create(:training_session, user: trainer, space: space, level: "Beginner")
    %w[cy bob ada].each { |name| session.users << create(:user, username: name) }
    allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
      original.call(**attributes.merge(level: "Expert"))
    end

    post certify_trainees_staff_training_session_path(session)

    expect(flash[:alert]).to eq("No one was certified. ada: A level is required. bob: A level is required. " \
      "cy: A level is required.")
  end

  {
    "en" => ["Your password was not changed:",
             "Password is too short. Password does not have enough unique characters."],
    "fr" => ["Votre mot de passe n'a pas été modifié :",
             "Mot de passe est trop court. Mot de passe ne contient pas assez de caractères différents."]
  }.each do |locale, (lead, rules)|
    it "names every rule a new password breaks (#{locale})" do
      user = create(:user, :regular_user)

      patch reset_password_confirmation_users_path,
            params: { token: user.generate_token_for(:password_reset), password: "a", password_confirmation: "a",
                      locale: locale }

      expect(flash[:alert]).to eq("#{lead} #{rules}")
    end
  end

  it "names both problems of a stored account when its space is changed from a page" do
    space = create(:space)
    admin = sign_in_as(:admin)
    admin.update_columns(username: "a b", how_heard_about_us: "x" * 300)

    put staff_dashboard_change_space_path, params: { space_id: space.id }

    expect(flash[:alert]).to eq("Space not changed: Username Your username may only contain alphanumeric characters. " \
      "How heard about us Maximum of 250 characters.")
  end

  it "names both problems of a question" do
    sign_in_as(:admin)

    post questions_path, params: { question: { description: "", level: "" } }

    expect(css_select(".alert").map { |alert| alert.text.squish }).to eq(
      ["Description This field is required. Level Selection is not valid. " \
       "A question needs at least two answers. A question must have exactly one correct answer."]
    )
  end
end
