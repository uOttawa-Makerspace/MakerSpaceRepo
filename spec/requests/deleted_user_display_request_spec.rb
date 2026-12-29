# frozen_string_literal: true

require "rails_helper"

# A deleted account is hidden from public pages only: staff and admin pages keep showing the person,
# marked "(deleted account)", and pages that non-staff users open show a neutral label or nothing.
RSpec.describe "Pages that show a deleted user", type: :request,
  mutant_expression: [
    "Admin::KeysController*",
    "Admin::SpacesController#edit",
    "Admin::TeamsController*",
    "CommentsController*",
    "CouponCodesController*",
    "DisplayUser*",
    "JobOrdersController*",
    "KeyCertificationsController#show",
    "KeyRequestsController*",
    "OrderItemsController*",
    "OrdersController*",
    "PrinterIssuesController*",
    "PrintersController#staff_printers",
    "PrintersController#staff_printers_updates",
    "ProficientProjectsController*",
    "Staff::ProficientProjectSessionsController*",
    "ProjectProposalsController*",
    "RepositoriesController*",
    "Staff::TapBoxConsoleController*",
    "VolunteerTasksController*",
    "VolunteersController*",
  ] do
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:gone) { create(:user, name: "Gone Person", username: "goneperson", email: "gone.person@uottawa.ca") }
  let(:gone_supervisor) { create(:user, :admin, name: "Gone Supervisor", username: "gonesupervisor") }
  let(:space) { create(:space) }

  def delete_account!(*users)
    users.each { |user| user.update_columns(deleted: true) }
  end

  def page_text
    Nokogiri::HTML(response.body).text.squish
  end

  def sign_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  describe "job order timeline (staff and admin)", mutant_expression: "JobOrdersController#timeline_modal" do
    before { seed_job_statuses! }

    let(:order) do
      make_job_order!(owner: create(:user)).tap do |o|
        o.job_order_statuses.create!(job_status: JobStatus.being_processed, user: gone)
      end
    end

    it "names a deleted actor with the deleted-account mark and no profile link" do
      delete_account!(gone)
      sign_in!(staff)
      get job_order_timeline_modal_path(order)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("(By: Gone Person (deleted account))")
      expect(page_text).not_to include("Unknown")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "still links a live actor to the profile" do
      sign_in!(staff)
      get job_order_timeline_modal_path(order)

      expect(response.body).to include(user_path(username: "goneperson"))
    end

    it "is closed to the customer" do
      delete_account!(gone)
      sign_in!(order.user)
      get job_order_timeline_modal_path(order)

      expect(response).to redirect_to(root_path)
      expect(response.body).not_to include("Gone Person")
    end
  end

  describe "volunteer shadowing shifts", mutant_expression: "VolunteersController#shadowing_shifts" do
    before do
      ShadowingHour.create!(user: gone, space: space, event_id: "evt-1", start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour)
      delete_account!(gone)
    end

    it "names the deleted volunteer to staff, without the email" do
      sign_in!(staff)
      get shadowing_shifts_volunteers_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)")
      expect(response.body).not_to include("gone.person@uottawa.ca")
      expect(response.body).to include(ERB::Util.html_escape(I18n.t("confirmations.shadowing_shifts.cancel_for", name: "Gone Person (deleted account)")))
      name = Nokogiri::HTML(response.body).at_css("span.fw-bold.text-body-emphasis.d-block.lh-sm.small")
      expect(name.text).to eq("Gone Person (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "shows staff the email of a live volunteer" do
      gone.update_columns(deleted: false)
      sign_in!(staff)
      get shadowing_shifts_volunteers_path

      expect(page_text).to include("gone.person@uottawa.ca")
    end

    it "does not show a volunteer the list of other volunteers' shifts" do
      sign_in!(create(:user, :volunteer_with_volunteer_program))
      get shadowing_shifts_volunteers_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Gone Person", "gone.person@uottawa.ca", "goneperson")
    end
  end

  describe "proficient project session (staff)", mutant_expression: "Staff::ProficientProjectSessionsController#show" do
    let(:approver) { create(:user, :admin, name: "Ada Approver", email: "ada.approver@uottawa.ca") }
    let(:record) do
      create(:proficient_project_session, user: approver, certification: create(:certification, user: gone))
    end

    def open_record
      sign_in!(staff)
      get staff_proficient_project_session_path(record)
      expect(response).to have_http_status(:ok)
    end

    it "leaves the email of a deleted earner empty and keeps the approver's" do
      record
      delete_account!(gone)
      open_record

      expect(page_text).to include("Gone Person (deleted account)", "ada.approver@uottawa.ca")
      expect(response.body).not_to include("gone.person@uottawa.ca")
    end

    it "leaves the email of a deleted approver empty and keeps the earner's" do
      record
      delete_account!(approver)
      open_record

      expect(page_text).to include("Ada Approver (deleted account)", "gone.person@uottawa.ca")
      expect(response.body).not_to include("ada.approver@uottawa.ca")
    end
  end

  describe "tap box console (staff)", mutant_expression: "Staff::TapBoxConsoleController#show" do
    it "names the user of a log row and keeps the name in the search string" do
      TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "Door opened", user: gone)
      delete_account!(gone)
      sign_in!(staff)
      get staff_tap_box_console_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)")
      expect(response.body).to include("gone person")
    end
  end

  describe "admin keys",
    mutant_expression: [
      "Admin::KeysController#requests",
      "Admin::KeysController*",
      "KeyRequestsController#show",
    ] do
    let!(:key) do
      create(:key, :regular_key_type, :held_status, space: space, user: gone, supervisor: gone_supervisor)
    end
    let!(:key_request) do
      create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: gone, supervisor: gone_supervisor, space: space)
    end

    before do
      create(:key_certification, user: gone)
      delete_account!(gone, gone_supervisor)
      sign_in!(admin)
    end

    it "lists the holder, supervisor and email of a deleted holder" do
      get admin_keys_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)", "Gone Supervisor (deleted account)", "gone.person@uottawa.ca")
    end

    it "shows the holder, supervisor, email and request on the key page" do
      get admin_key_path(key)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)", "Gone Supervisor (deleted account)", "gone.person@uottawa.ca")
      expect(page_text).to include("View Certifications")
    end

    it "lists the requester, supervisor and email on the requests page" do
      get requests_admin_keys_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)", "Gone Supervisor (deleted account)", "gone.person@uottawa.ca")
    end

    it "shows the requester, supervisor and email on the key request page" do
      get key_request_path(key_request)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)", "Gone Supervisor (deleted account)", "gone.person@uottawa.ca")
    end
  end

  describe "key request page for a non-admin", mutant_expression: "KeyRequestsController#show" do
    it "does not show another user's request to staff" do
      key_request = create(:key_request, :status_waiting_for_approval, :all_questions_answered, user: gone, supervisor: admin, space: space)
      delete_account!(gone)
      sign_in!(staff)
      get key_request_path(key_request)

      expect(response).to redirect_to(staff_dashboard_index_path)
      expect(response.body).not_to include("Gone Person")
    end
  end

  describe "orders (admin)", mutant_expression: "OrdersController#index" do
    it "names a deleted customer on the all-orders list and does not link the profile" do
      create(:order, :completed, user: gone)
      delete_account!(gone)
      sign_in!(admin)
      get orders_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("goneperson (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "does not list other customers' orders to a regular user" do
      create(:order, :completed, user: gone)
      delete_account!(gone)
      sign_in!(create(:user))
      get orders_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("goneperson")
    end
  end

  describe "project proposal listings", mutant_expression: "ProjectProposalsController#projects_assigned" do
    let!(:proposal) { create(:project_proposal, :joined, :approved, user: gone, admin: gone_supervisor) }

    before { delete_account!(gone, gone_supervisor) }

    it "names the proposer and reviewer to an admin" do
      sign_in!(admin)
      get projects_assigned_project_proposals_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("goneperson (deleted account)", "gonesupervisor (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "shows no proposer or reviewer to a regular user" do
      sign_in!(create(:user))
      get projects_assigned_project_proposals_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("goneperson", "gonesupervisor", "Gone Person")
    end
  end

  describe "certification counts in the key list", mutant_expression: "Admin::KeysController*" do
    let(:staff_files) { KeyCertification::NUMBER_OF_STAFF_FILES }

    before do
      allow_any_instance_of(KeyCertification).to receive(:get_key_certs_attached).and_return(7)
      sign_in!(admin)
    end

    it "shows no counts for a holder with a certification but no key request" do
      create(:key, :regular_key_type, :held_status, space: space, user: gone, supervisor: admin)
      create(:key_certification, user: gone)
      get admin_keys_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("0/#{staff_files} (staff)")
      expect(page_text).not_to include("7/#{staff_files} (staff)")
    end

    it "shows the counts of a deleted holder who has a key request" do
      create(:key, :regular_key_type, :held_status, space: space, user: gone, supervisor: admin)
      create(:key_request, :status_approved, :all_questions_answered, user: gone, supervisor: admin, space: space)
      create(:key_certification, user: gone)
      delete_account!(gone)
      get admin_keys_path

      expect(page_text).to include("7/#{staff_files} (staff)")
    end
  end

  describe "repository comments", mutant_expression: ["RepositoriesController#show", "CommentsController#vote"] do
    let(:repository) { create(:repository, owner: create(:user), share_type: "public") }
    let!(:comment) { create(:comment, repository: repository, user: gone, username: gone.username, content: "Still here") }

    before { delete_account!(gone) }

    it "shows a neutral author to a guest, with no username, profile link or reputation" do
      get repository_path(repository.user_username, repository.slug)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Still here", "Deleted user")
      expect(response.body).not_to include("goneperson")
    end

    it "shows the same neutral author to a signed-in user" do
      viewer = create(:user, :regular_user)
      sign_in!(viewer)
      get repository_path(repository.user_username, repository.slug)

      expect(page_text).to include("Still here", "Deleted user")
      expect(response.body).not_to include("goneperson")
    end

    it "counts a vote on the comment without changing any reputation" do
      voter = create(:user, :regular_user)
      sign_in!(voter)
      post comments_vote_path(repository.id), params: { comment_id: comment.id, downvote: "f" }

      expect(response).to have_http_status(:found)
      expect(comment.reload.upvote).to eq(1)
      expect(Upvote.where(comment_id: comment.id, user_id: voter.id).count).to eq(1)
    end
  end

  describe "space managers (admin)", mutant_expression: "Admin::SpacesController#edit" do
    it "keeps a deleted manager, marked and with the button that removes them" do
      join = SpaceManagerJoin.create!(user: gone_supervisor, space: space)
      delete_account!(gone_supervisor)
      sign_in!(admin)
      get edit_admin_space_path(space)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Supervisor (deleted account)")
      expect(response.body).not_to include(user_path(username: "gonesupervisor"))
      expect(response.body).to include("space_manager_join_id=#{join.id}")
    end
  end

  describe "team pages (admin)", mutant_expression: "Admin::TeamsController*" do
    let(:team) { Team.create!(name: "Makers") }

    before do
      TeamMembership.create!(team: team, user: create(:user, name: "Here Person"), role: :captain)
      TeamMembership.create!(team: team, user: gone, role: :regular_member)
      delete_account!(gone)
      sign_in!(admin)
    end

    it "opens the team and its captain choice with a deleted member" do
      get admin_team_path(team)
      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Here Person")

      get edit_admin_team_path(team)
      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Here Person")
    end
  end

  describe "redeemed coupon codes (admin)", mutant_expression: "CouponCodesController*" do
    it "names a deleted redeemer without a profile link" do
      create(:coupon_code, user: gone)
      delete_account!(gone)
      sign_in!(admin)
      get coupon_codes_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end
  end

  describe "printer issues (staff)", mutant_expression: "PrinterIssuesController*" do
    let!(:open_issue) { create(:printer_issue, reporter: gone) }

    before do
      create(:printer_issue, :inactive, reporter: gone)
      delete_account!(gone)
      sign_in!(staff)
    end

    it "names a deleted reporter on the open and the closed lists" do
      get printer_issues_path

      expect(response).to have_http_status(:ok)
      expect(page_text.scan("Gone Person (deleted account)").size).to eq(2)
    end

    it "names a deleted reporter with the username on the issue page" do
      get printer_issue_path(open_issue)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Reporter: goneperson (deleted account) - Gone Person (deleted account)")
    end

    it "gives no reporter name for a deleted account in the JSON list" do
      get printer_issues_path(format: :json)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["issues"].pluck("reporter")).to eq([nil, nil])
    end
  end

  describe "printer pages (staff)",
    mutant_expression: ["PrintersController#staff_printers", "PrintersController#staff_printers_updates"] do
    before do
      PrinterSession.create!(user: gone, printer: create(:printer, :Random), in_use: true)
      delete_account!(gone)
      sign_in!(staff)
    end

    it "names the deleted user of the last session on the assignment page" do
      get staff_printers_printers_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("User: goneperson (deleted account)")
    end

    it "names the deleted user of a running session and links no profile" do
      get staff_printers_updates_printers_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("goneperson (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "fills in no username for the failed-print mail, which goes to a live account only" do
      get staff_printers_updates_printers_path

      buttons = Nokogiri::HTML(response.body).css(".print-failed-button")
      expect(buttons.map { |button| button["data-username"] }).to eq([""])
    end
  end

  describe "proficient project submissions (admin)",
    mutant_expression: ["ProficientProjectsController*", "OrderItemsController*"] do
    let!(:item) do
      create(:order_item, order: create(:order, :completed, user: gone), status: "Waiting for approval")
    end

    before do
      delete_account!(gone)
      sign_in!(admin)
    end

    it "keeps a deleted member's waiting submission, named and without a profile link" do
      get requests_proficient_projects_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("goneperson (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"))
    end

    it "names the member in the submission's dialog" do
      get order_item_order_item_modal_path(item)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("User: goneperson (deleted account)")
    end

    def decide(action)
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs do
        post "/proficient_projects/#{action}_project",
             params: { oi_id: item.id, order_item: { admin_comments: "Seen" } }
      end
    end

    def expect_stored(status, flash_key, message)
      expect(response).to redirect_to(requests_proficient_projects_path)
      expect(flash[flash_key]).to eq(I18n.t("proficient_projects.flash.#{message}"))
      expect(item.reload).to have_attributes(status: status, admin_comments: "Seen")
    end

    it "stores an approval with its badge, and mails nobody" do
      decide("approve")

      expect_stored("Awarded", :notice, "approved")
      expect(Certification.where(user_id: gone.id, active: true).count).to eq(1)
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "stores a revocation, and mails nobody" do
      decide("revoke")

      expect_stored("Revoked", :alert_yellow, "revoked")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    { "approve" => "passed", "revoke" => "failed" }.each do |action, outcome|
      it "still mails a member whose account exists once on #{action}" do
        gone.update_columns(deleted: false)
        decide(action)

        mail = ActionMailer::Base.deliveries.sole
        expect(mail.to).to eq(["gone.person@uottawa.ca"])
        expect(mail.html_part&.body&.decoded || mail.body.decoded).to include(outcome)
      end
    end
  end

  describe "key certification page (admin)", mutant_expression: "KeyCertificationsController#show" do
    it "names a deleted owner" do
      certification = create(:key_certification, user: gone)
      delete_account!(gone)
      sign_in!(admin)
      get key_certification_path(certification)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Person (deleted account)")
    end
  end

  describe "volunteer tasks", mutant_expression: "VolunteerTasksController*" do
    let(:task) { create(:volunteer_task, space: space) }

    before do
      { gone_supervisor => "Staff", gone => "Volunteer" }.each do |user, type|
        VolunteerTaskJoin.create!(volunteer_task: task, user: user, user_type: type, state: "joined", active: true)
      end
      delete_account!(gone, gone_supervisor)
      sign_in!(admin)
    end

    it "names the deleted responsible staff member on the task cards" do
      get volunteer_tasks_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Supervisor (deleted account)")
    end

    it "names the deleted staff member and volunteer on the task page, without profile links" do
      get volunteer_task_path(task)

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Gone Supervisor (deleted account)", "Gone Person (deleted account)")
      expect(response.body).not_to include(user_path(username: "goneperson"), user_path(username: "gonesupervisor"))
    end

    it "shows a volunteer a neutral label on the task cards" do
      sign_in!(create(:user, :volunteer_with_volunteer_program))
      get volunteer_tasks_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Deleted user")
      expect(response.body).not_to include("Gone Supervisor", "gonesupervisor")
    end

    it "shows a volunteer a neutral label for both on the task page" do
      sign_in!(create(:user, :volunteer_with_volunteer_program))
      get volunteer_task_path(task)

      expect(response).to have_http_status(:ok)
      # Once for each person: the circles beside the names hold the first letter only.
      expect(page_text.scan("Deleted user").size).to eq(2)
      expect(response.body).not_to include("Gone Person", "Gone Supervisor", "goneperson", "gonesupervisor")
    end
  end

  describe "job order page of a deleted customer (staff)", mutant_expression: "JobOrdersController#show" do
    before { seed_job_statuses! }

    let(:service) { create(:job_service, internal_price: 10, external_price: 15) }
    let(:order) { make_job_order!(owner: gone) }
    let(:task) do
      order.job_tasks.create!(title: "Print", job_type: service.job_service_group.job_type, job_service: service)
    end

    # The service price in the quote form of the order, once its customer's account is deleted.
    def shown_service_price
      delete_account!(gone)
      sign_in!(staff)
      get job_order_path(order)
      Nokogiri::HTML(response.body).at_css("#task_#{task.id}_service_price")["value"].to_f
    end

    it "opens with the priced services of its tasks" do
      task.create_job_task_quote!(price: 1, service_price: 4, service_quantity: 1)

      expect(shown_service_price).to eq(4)
      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Name: Gone Person (deleted account)")
    end

    it "suggests the internal price for an internal customer" do
      gone.update_columns(identity: "undergrad")
      task.create_job_task_quote!(price: 1, service_quantity: 1)

      expect(shown_service_price).to eq(10)
    end

    it "suggests the external price for a customer from outside" do
      task.create_job_task_quote!(price: 1, service_quantity: 1)

      expect(shown_service_price).to eq(15)
    end
  end

  describe "locker tables (staff and admin)" do
    let(:gone) do
      create(:user, name: "Gone Person", username: "goneperson", email: "gone.person@uottawa.ca", student_id: "7654321")
    end
    let!(:rental) { create(:locker_rental, :active, rented_by: gone) }

    before do
      allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
      sign_in!(admin)
    end

    def inventory_renter_cell
      get lockers_path
      expect(response).to have_http_status(:ok)
      Nokogiri::HTML(response.body).css("tr[data-locker-id='#{rental.locker_id}'] td")[4]
    end

    def rental_table_renter_cells
      get admin_locker_rentals_path
      expect(response).to have_http_status(:ok)
      Nokogiri::HTML(response.body).css("table[data-datatable] tbody tr td:nth-child(3)")
    end

    it "marks a deleted renter in the inventory, unlinked, and searches only by what the row shows" do
      delete_account!(gone)
      cell = inventory_renter_cell

      expect(cell.text.squish).to eq("goneperson (deleted account) Gone Person")
      expect(cell.css("a, .link-primary")).to be_empty
      expect(cell["data-search"].squish).to eq("Gone Person goneperson (deleted account)")
    end

    it "keeps a live renter linked and searchable by name, username, email and student number" do
      cell = inventory_renter_cell

      expect(cell.text.squish).to eq("goneperson Gone Person")
      expect(cell.css("a.link-primary").map { |a| a["href"] }).to eq([user_path("goneperson")])
      expect(cell["data-search"]).to eq("Gone Person goneperson gone.person@uottawa.ca 7654321")
    end

    it "marks a deleted renter in the rental tables, unlinked" do
      delete_account!(gone)
      cells = rental_table_renter_cells

      expect(cells.map { |cell| cell.text.squish }).to eq(["goneperson (deleted account)"])
      expect(cells.css("a")).to be_empty
    end

    it "keeps a live renter linked in the rental tables" do
      cells = rental_table_renter_cells

      expect(cells.map { |cell| cell.text.squish }).to eq(["goneperson"])
      expect(cells.css("a").map { |a| a["href"] }).to eq([user_path("goneperson")])
    end

    def add_deleted_renters(number)
      number.times do
        renter = create(:locker_rental, :active).rented_by
        delete_account!(renter)
      end
    end

    it "loads deleted renters of the inventory without a query per row" do
      delete_account!(gone)
      problems = ListPageQueries.problems(
        load_page: -> { get(lockers_path) }, add_rows: method(:add_deleted_renters),
        rows_shown: -> { Nokogiri::HTML(response.body).css("tr[data-locker-id]").size }
      )
      expect(problems).to eq([])
    end

    it "loads deleted renters of the rental tables without a query per row" do
      delete_account!(gone)
      problems = ListPageQueries.problems(
        load_page: -> { get(admin_locker_rentals_path) }, add_rows: method(:add_deleted_renters),
        rows_shown: -> { Nokogiri::HTML(response.body).css("table[data-datatable] tbody tr").size }
      )
      expect(problems).to eq([])
    end
  end

  describe "the real associations", mutant_expression: "DisplayUser*" do
    before { delete_account!(gone, gone_supervisor) }

    it "hide a deleted account while the display associations return it" do
      key = create(:key, :regular_key_type, space: space, user: gone, supervisor: gone_supervisor)
      key_request = create(:key_request, :all_questions_answered, user: gone, supervisor: gone_supervisor, space: space)

      [key, key_request].each do |record|
        reloaded = record.class.find(record.id)
        expect(reloaded.user).to be_nil
        expect(reloaded.supervisor).to be_nil
        expect(reloaded.display_user).to eq(gone)
        expect(reloaded.display_supervisor).to eq(gone_supervisor)
      end
    end

    it "hide a deleted account on the other records too" do
      status = JobOrderStatus.new(user_id: gone.id)
      order = create(:order, user: create(:user)).tap { |o| o.update_columns(user_id: gone.id) }
      log = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "x", user: gone)
      shift = ShadowingHour.create!(user: gone, space: space, start_time: 1.day.from_now, end_time: 1.day.from_now + 1.hour)
      proposal = create(:project_proposal, user: gone, admin: gone_supervisor)

      expect([status, Order.find(order.id), log.reload, shift.reload, proposal.reload].map(&:user)).to all(be_nil)
      expect([status, Order.find(order.id), log.reload, shift.reload, proposal.reload].map(&:display_user)).to all(eq(gone))
      expect(proposal.admin).to be_nil
      expect(proposal.display_admin).to eq(gone_supervisor)
    end
  end
end
