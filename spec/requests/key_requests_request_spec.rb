require "rails_helper"

# Chunk 15: KeyRequestsController (wizard staff / Teams members fill in to
# request a physical key). Gate `ensure_can_request_keys`: staff, admin
# or Teams-program members; guests go to the sign-in page, everyone else to root with
# "You don't have access to that page.". The wizard is an in-place status machine:
# in_progress -> (step 6) waiting_for_approval -> (admin) approved.
RSpec.describe "Key requests", type: :request, mutant_expression: "KeyRequestsController*" do
  let!(:space) { create(:space) }
  let!(:supervisor) { create(:user, :admin) }
  let(:valid_attrs) do
    {
      student_number: "300123456",
      phone_number: "613-555-1234",
      emergency_contact: "Jane Doe",
      emergency_contact_relation: "Mother",
      emergency_contact_phone_number: "613-555-9876",
      space_id: space.id,
      user_status: "student",
      supervisor_id: supervisor.id
    }
  end
  let(:answers) { (1..KeyRequest::NUMBER_OF_QUESTIONS).to_h { |i| ["question_#{i}", "answer #{i}"] } }

  def teams_member
    create(:user, :regular_user).tap { |u| Program.create!(user: u, program_type: Program::TEAMS) }
  end

  describe "auth matrix", mutant_expression: ["KeyRequestsController*", "KeyAreaAccess#ensure_can_request_keys"] do
    paths = {
      index: -> { get key_requests_path },
      new: -> { get new_key_request_path },
      create: -> { post key_requests_path, params: { key_request: { student_number: "1" } } },
      show: -> { get key_request_path(1) },
      steps: -> { get key_request_steps_path(1, step: 1) }
    }
    paths.each do |name, call|
      %i[regular volunteer].each do |role|
        it "#{name}: bounces a #{role} to root" do
          sign_in_as(role)
          instance_exec(&call)
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq("You don't have access to that page.")
        end
      end
    end

    paths.each do |name, call|
      it "#{name}: sends a guest to the sign-in page" do
        instance_exec(&call)
        expect(response.location).to start_with("http://www.example.com/login")
      end
    end

    it "remembers the page a guest asked for" do
      get key_requests_path
      expect(response).to redirect_to(login_path(back_to: key_requests_path))
    end

    it "does not persist a request created by a guest or regular user" do
      expect { post key_requests_path, params: { key_request: valid_attrs } }.not_to change(KeyRequest, :count)
      sign_in_as(:regular)
      expect { post key_requests_path, params: { key_request: valid_attrs } }.not_to change(KeyRequest, :count)
    end

    it "refuses a user status outside the list with a message and creates nothing" do
      log_in!(teams_member)
      expect { post key_requests_path, params: { key_request: valid_attrs.merge(user_status: "bogus") } }
        .not_to change(KeyRequest, :count)
      expect(flash[:alert]).to include("The user status is not valid")
    end

    it "admits a Teams-program member" do
      log_in!(teams_member)
      get new_key_request_path
      expect(response).to have_http_status(:ok)
    end

    it "admits an admin" do
      sign_in_as(:admin)
      get new_key_request_path
      expect(response).to have_http_status(:ok)
    end
  end

  describe "finding the request", mutant_expression: "KeyRequestsController*" do
    let!(:staff) { sign_in_as(:staff) }
    let!(:key_request) { create(:key_request, :status_in_progress, user: staff, supervisor: supervisor, space: space) }

    it "uses the request in the path when the query string carries an empty id as well" do
      get key_request_steps_path(key_request_id: key_request.id, step: 1, id: "")
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to be_nil
    end
  end

  describe "index routing", mutant_expression: "KeyRequestsController#index" do
    let!(:staff) { sign_in_as(:staff) }

    it "sends a user without a request to the new form" do
      get key_requests_path
      expect(response).to redirect_to(new_key_request_path)
    end

    it "sends in-progress requests to step 1 and others to the show page" do
      kr = create(:key_request, :status_in_progress, user: staff, supervisor: supervisor, space: space)
      get key_requests_path
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      kr.update_columns(status: KeyRequest.statuses[:waiting_for_approval])
      get key_requests_path
      expect(response).to redirect_to(key_request_path(kr.id))
    end
  end

  describe "POST create", mutant_expression: "KeyRequestsController#create" do
    let!(:staff) { sign_in_as(:staff) }

    it "creates an in_progress request for the current user and goes to step 2" do
      expect { post key_requests_path, params: { key_request: valid_attrs } }.to change(KeyRequest, :count).by(1)
      kr = KeyRequest.last
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 2))
      expect(kr).to have_attributes(user_id: staff.id, status: "in_progress", space_id: space.id, supervisor_id: supervisor.id)
    end

    it "forces user and status regardless of submitted values" do
      post key_requests_path, params: { key_request: valid_attrs.merge(status: "approved", user_id: supervisor.id) }
      expect(KeyRequest.last).to have_attributes(user_id: staff.id, status: "in_progress")
    end

    it "re-renders new with an alert on invalid data (status 200)" do
      expect { post key_requests_path, params: { key_request: valid_attrs.merge(phone_number: "abc") } }.not_to change(KeyRequest, :count)
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with("The key request was not started. Phone number")
      get new_key_request_path
      expect(flash[:alert]).to be_nil
    end

    { "en" => "The supervisor must be an admin",
      "fr" => "Le superviseur doit être administrateur" }.each do |locale, message|
      it "refuses a supervisor who is not an admin, saying so in #{locale}" do
        attrs = valid_attrs.merge(supervisor_id: create(:user, :staff).id)
        expect { post key_requests_path, params: { key_request: attrs, locale: locale } }
          .not_to change(KeyRequest, :count)
        expect(response).to have_http_status(:ok)
        expect(flash[:alert]).to include(message)
      end
    end

    it "refuses a second request with a notice" do
      create(:key_request, :status_in_progress, user: staff, supervisor: supervisor, space: space)
      expect { post key_requests_path, params: { key_request: valid_attrs } }.not_to change(KeyRequest, :count)
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:notice]).to eq("You already have a key request. You can edit your current key request.")
      get new_key_request_path
      expect(response).to redirect_to(staff_dashboard_index_path)
    end
  end

  describe "wizard steps",
    mutant_expression: %w[
      KeyRequestsController#steps
      KeyRequestsController#update_steps
      KeyRequestsController#ensure_editable
      KeyRequestsController#key_request_params
      KeyRequestsController#normalize_boolean_fields
      KeyRequestsController#redirect_to_first_step
      KeyRequestsController#submit_key_request
      KeyRequestsController#wizard_step
    ] do
    let!(:staff) { sign_in_as(:staff) }
    let!(:kr) { create(:key_request, :status_in_progress, user: staff, supervisor: supervisor, space: space) }

    it "renders each step view" do
      (1..5).each do |step|
        get key_request_steps_path(key_request_id: kr.id, step: step)
        expect(response).to have_http_status(:ok)
      end
    end

    it "defaults to step 1 without a step param" do
      get key_request_steps_path(key_request_id: kr.id)
      expect(response).to have_http_status(:ok)
    end

    it "saves acknowledgements, coercing the string true to booleans" do
      kr.update_columns(read_lab_rules: false, read_policies: false, read_agreement: false)
      patch key_request_steps_path(key_request_id: kr.id, step: 3), params: { key_request: { read_lab_rules: "true" } }
      expect(response).to have_http_status(:ok)
      expect(kr.reload.read_lab_rules).to be true
    end

    it "saves safety-questionnaire answers while in progress" do
      patch key_request_steps_path(key_request_id: kr.id, step: 4), params: { key_request: { question_1: "911" } }
      expect(kr.reload.question_1).to eq("911")
    end

    it "saves every field the wizard's forms send" do
      department = create(:space)
      fields = answers.merge("student_number" => "300999999", "phone_number" => "613-555-0001",
                             "emergency_contact" => "Sam Contact", "emergency_contact_relation" => "Sibling",
                             "emergency_contact_phone_number" => "613-555-0002", "space_id" => department.id,
                             "user_status" => "professor", "supervisor_id" => create(:user, :admin).id)
      kr.update_columns(read_lab_rules: false, read_policies: false, read_agreement: false)
      patch key_request_steps_path(key_request_id: kr.id, step: 4),
            params: { key_request: fields.merge(read_lab_rules: "true", read_policies: "true", read_agreement: "true") }
      expect(kr.reload).to have_attributes(fields.merge("read_lab_rules" => true, "read_policies" => true,
                                                        "read_agreement" => true))
    end

    it "records an acknowledgement only for the value its button sends" do
      kr.update_columns(read_lab_rules: false, read_policies: false, read_agreement: false)
      %i[read_lab_rules read_policies read_agreement].each do |field|
        patch key_request_steps_path(key_request_id: kr.id, step: 3), params: { key_request: { field => "1" } }
        expect(kr.reload[field]).to be(false)
      end
    end

    it "keeps the acknowledgements already given when a step does not send them" do
      patch key_request_steps_path(key_request_id: kr.id, step: 4),
            params: { key_request: { phone_number: "6135550003" } }
      expect(kr.reload).to have_attributes(read_lab_rules: true, read_policies: true, read_agreement: true)
    end

    it "shows the first step for an empty step, and refuses one that is not a number" do
      get key_request_steps_path(key_request_id: kr.id, step: "")
      expect(response.body).to include("key_request[student_number]")
      get key_request_steps_path(key_request_id: kr.id)
      expect(response.body).to include("key_request[student_number]")
      get key_request_steps_path(key_request_id: kr.id, step: "two")
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      expect(flash[:alert]).to eq("Invalid step number")
    end

    it "does not submit a complete request from a step that does not exist" do
      kr.update!(answers)
      patch key_request_steps_path(key_request_id: kr.id, step: 9)
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      expect(flash[:alert]).to eq("Invalid step number")
      expect(kr.reload.status).to eq("in_progress")
    end

    it "goes back to the first step when the first step's own fields are refused" do
      [{ step: 1 }, {}].each do |step|
        patch key_request_steps_path(step.merge(key_request_id: kr.id)),
              params: { key_request: { phone_number: "bad" } }
        expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      end
    end

    { approved: "approved", waiting_for_approval: "submitted and waiting for approval" }.each do |status, words|
      it "says a request that is #{words} cannot be edited until an admin sends it back" do
        kr.update!(answers.merge(status: status))
        get key_request_steps_path(key_request_id: kr.id, step: 1)
        expect(response).to redirect_to(key_request_path(kr.id))
        expect(flash[:alert]).to eq("This key request is already #{words}, so it cannot be edited. " \
                                    "An admin must send it back before you can change it.")
      end
    end

    it "goes to the request page with a message when the model refuses the submission without an error" do
      kr.update!(answers)
      allow_any_instance_of(KeyRequest).to receive(:submit).and_return(false)
      patch key_request_steps_path(key_request_id: kr.id, step: 6)
      expect(response).to redirect_to(key_request_path(kr.id))
      expect(flash[:alert]).to eq("This key request was already submitted, so it cannot be submitted again.")
    end

    it "redirects back one step with an alert when the update is invalid" do
      patch key_request_steps_path(key_request_id: kr.id, step: 3), params: { key_request: { phone_number: "bad" } }
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 2))
      expect(flash[:alert]).to start_with("This step of the key request was not saved. Phone number")
    end

    it "a GET never writes: submitted fields are ignored and step 6 does not submit" do
      kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true))
      get key_request_steps_path(key_request_id: kr.id, step: 2), params: { key_request: { phone_number: "613-555-9999" } }
      expect(response).to have_http_status(:ok)
      expect(kr.reload.phone_number).not_to eq("613-555-9999")
      get key_request_steps_path(key_request_id: kr.id, step: 6)
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 5))
      expect(kr.reload.status).to eq("in_progress")
    end

    it "the wizard forms submit with PATCH" do
      get key_request_steps_path(key_request_id: kr.id, step: 3)
      form = Nokogiri::HTML(response.body).at_css("form[action='#{key_request_steps_path(key_request_id: kr.id)}']")
      expect(form.at_css("input[name='_method']")["value"]).to eq("patch")
    end

    it "redirects an out-of-range step back to step 1" do
      get key_request_steps_path(key_request_id: kr.id, step: 9)
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      expect(flash[:alert]).to eq("Invalid step number")
    end

    it "does not submit step 6 until every question is answered" do
      patch key_request_steps_path(key_request_id: kr.id, step: 6)
      expect(response).to redirect_to(key_request_steps_path(key_request_id: kr.id, step: 1))
      expect(flash[:alert]).to start_with("The key request was not submitted. Fill in every required field. Question 1")
      expect(kr.reload.status).to eq("in_progress")
    end

    it "submits at step 6 once complete, moving to waiting_for_approval" do
      kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true))
      patch key_request_steps_path(key_request_id: kr.id, step: 6)
      expect(response).to redirect_to(key_request_path(kr.id))
      expect(flash[:notice]).to start_with("You have successfully submitted the key request form")
      expect(kr.reload.status).to eq("waiting_for_approval")
    end

    it "says it was already submitted when another request submitted it first, and mails nobody" do
      kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true))
      allow_any_instance_of(KeyRequest).to receive(:submit).and_wrap_original do |original|
        KeyRequest.where(id: kr.id).update_all(status: KeyRequest.statuses.fetch("approved"))
        original.call
      end
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { patch key_request_steps_path(key_request_id: kr.id, step: 6) }
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(response).to redirect_to(key_request_path(kr.id))
      follow_redirect!
      expect(Nokogiri::HTML(response.body).css("[role=alert]").text.squish)
        .to include("This key request was already submitted, so it cannot be submitted again.")
      expect(kr.reload.status).to eq("approved")
    end

    # A second tab submits the request after this one found it editable and before it saves.
    { "waiting_for_approval" => "submitted and waiting for approval", "approved" => "approved" }.each do |status, state|
      [3, 6].each do |step|
        it "keeps the answers of a request that became #{status} while step #{step} was being sent" do
          kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true))
          allow(KeyRequest).to receive(:find_by).and_wrap_original do |original, *args, **kwargs|
            original.call(*args, **kwargs).tap do
              KeyRequest.where(id: kr.id).update_all(status: KeyRequest.statuses.fetch(status))
            end
          end
          perform_enqueued_jobs do
            patch key_request_steps_path(key_request_id: kr.id, step: step),
                  params: { key_request: { "question_1" => "Changed" } }
          end

          expect(response).to redirect_to(key_request_path(kr.id))
          expect(flash[:alert]).to eq("This key request is already #{state}, so it cannot be edited. " \
                                      "An admin must send it back before you can change it.")
          expect(flash[:notice]).to be_nil
          expect(KeyRequest.where(id: kr.id).pick("question_1", :status))
            .to eq([answers.fetch("question_1"), status])
          expect(ActionMailer::Base.deliveries).to be_empty
        end
      end
    end

    it "saves the last answers and submits the request in one step" do
      kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true, "question_1" => nil))
      patch key_request_steps_path(key_request_id: kr.id, step: 6), params: { key_request: { "question_1" => "911" } }

      expect(flash[:notice]).to start_with("You have successfully submitted the key request form")
      expect(kr.reload).to have_attributes("question_1" => "911", status: "waiting_for_approval")
    end

    %i[approved waiting_for_approval].each do |status|
      context "when #{status}" do
        before { kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true, status: status)) }

        (1..6).each do |step|
          it "refuses an owner PATCH of step #{step} and changes nothing" do
            patch key_request_steps_path(key_request_id: kr.id, step: step), params: { key_request: { supervisor_id: staff.id, phone_number: "613-555-4444" } }
            expect(response).to redirect_to(key_request_path(kr.id))
            expect(flash[:alert]).to start_with("This key request is already")
            expect(kr.reload).to have_attributes(status: status.to_s, supervisor_id: supervisor.id)
            expect(kr.phone_number).not_to eq("613-555-4444")
          end
        end

        it "does not show the edit link on the request page" do
          get key_request_path(kr.id)
          expect(response.body).not_to include("Edit Request")
        end
      end
    end

    context "after an admin denied the request" do
      before do
        kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true, status: :waiting_for_approval))
        kr.deny("Supervisor must be a professor")
      end

      it "shows the owner the denied badge, the reason and the edit link" do
        get key_request_path(kr.id)
        doc = Nokogiri::HTML(response.body)
        expect(doc.css("span.badge.bg-danger").text.squish).to eq("Denied")
        expect(response.body).to include("Supervisor must be a professor", "Edit Request")
      end

      it "says no reason was given when there is none" do
        kr.update!(denial_reason: nil)
        get key_request_path(kr.id)
        expect(response.body).to include("No reason was given.")
      end

      it "lets the owner edit the request" do
        patch key_request_steps_path(key_request_id: kr.id, step: 1), params: { key_request: { phone_number: "613-555-4444" } }
        expect(kr.reload).to have_attributes(phone_number: "613-555-4444", status: "denied", denial_reason: "Supervisor must be a professor")
      end

      it "resubmits for approval, clearing the reason" do
        patch key_request_steps_path(key_request_id: kr.id, step: 6)
        expect(response).to redirect_to(key_request_path(kr.id))
        expect(kr.reload).to have_attributes(status: "waiting_for_approval", denial_reason: nil)
      end

      it "sends the owner of a denied request to the request page from the index" do
        get key_requests_path
        expect(response).to redirect_to(key_request_path(kr.id))
      end
    end

    # :status is not permitted on steps, so the requester cannot self-approve
    it "ignores status=approved from the owner (no self-approval)" do
      kr.update!(answers.merge(read_lab_rules: true, read_policies: true, read_agreement: true))
      patch key_request_steps_path(key_request_id: kr.id, step: 5), params: { key_request: { status: "approved" } }
      expect(response).to have_http_status(:ok)
      expect(kr.reload.status).to eq("in_progress")
    end

    it "cannot change the owner through steps" do
      patch key_request_steps_path(key_request_id: kr.id, step: 1), params: { key_request: { user_id: supervisor.id, phone_number: "613-555-0000" } }
      expect(kr.reload).to have_attributes(user_id: staff.id, phone_number: "613-555-0000")
    end

    it "redirects non-owners (even admins) away from another user's wizard" do
      sign_in_as(:admin)
      patch key_request_steps_path(key_request_id: kr.id, step: 1), params: { key_request: { phone_number: "613-555-1111" } }
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("You don't have the permission to edit this key request.")
      expect(kr.reload.phone_number).not_to eq("613-555-1111")
    end

    it "redirects an unknown key request with an alert" do
      get key_request_steps_path(key_request_id: 0, step: 1)
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("Key was not found.")
    end
  end

  describe "GET show", mutant_expression: "KeyRequestsController#show" do
    let!(:owner) { create(:user, :staff) }
    let!(:kr) { create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: owner, supervisor: supervisor, space: space) }

    it "renders for the owner" do
      log_in!(owner)
      get key_request_path(kr)
      expect(response).to have_http_status(:ok)
    end

    it "says in words, for screen readers, which agreements were accepted" do
      kr.update_columns(read_agreement: false)
      log_in!(owner)
      get key_request_path(kr)

      said = Nokogiri::HTML(response.body).css("span:has(> span.visually-hidden)").map { |label| label.text.squish }
      expect(said).to include("Lab Rules: accepted", "Policies: accepted", "Agreement: not accepted")
    end

    it "links the requester's key certification" do
      certification = create(:key_certification, user: owner)
      log_in!(owner)
      get key_request_path(kr)
      expect(Nokogiri::HTML(response.body).css("a[href='#{key_certification_path(certification.id)}']")).not_to be_empty
    end

    it "renders for an admin" do
      sign_in_as(:admin)
      get key_request_path(kr)
      expect(response).to have_http_status(:ok)
    end

    it "redirects another staff member to the dashboard with an alert" do
      sign_in_as(:staff)
      get key_request_path(kr)
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("You don't have the permissions to view this")
    end

    it "redirects an unknown id with an alert" do
      sign_in_as(:staff)
      get key_request_path(0)
      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(flash[:alert]).to eq("Key was not found.")
    end
  end
end
