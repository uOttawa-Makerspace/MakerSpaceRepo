# frozen_string_literal: true

require "rails_helper"

# Chunk 13: VolunteerTaskRequestsController. The listings need staff or volunteer-program
# membership, create_request the same plus an active join, update_approval staff; the listing scope differs for staff. Approval creates CC money and an approved
# VolunteerHour and emails the requester.
RSpec.describe "Volunteer task requests (HTTP contract)",
  type: :request,
  mutant_expression: "VolunteerTaskRequestsController*" do
  include FailingMailServer

  let(:task) { create(:volunteer_task, title: "tour guide", cc: 12, hours: 3.5) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let(:other_volunteer) { create(:user, :volunteer_with_volunteer_program) }

  before { ActionMailer::Base.deliveries.clear }

  def ivar(name)
    controller.instance_variable_get(name)
  end

  describe "GET /volunteer_task_requests (index)", mutant_expression: "VolunteerTaskRequestsController#index" do
    it "guest: redirects to login" do
      get volunteer_task_requests_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_task_requests"))
    end

    %i[regular role_only].each do |role|
      it "#{role}: redirects to root with an alert" do
        vol_sign_in_as(role)
        get volunteer_task_requests_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
      end
    end

    %i[volunteer staff admin].each do |role|
      it "#{role}: renders" do
        vol_sign_in_as(role)
        get volunteer_task_requests_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "shows a volunteer only their own requests, with counts" do
      mine = create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
      create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)
      theirs = create(:volunteer_task_request, :not_processed, user: other_volunteer, volunteer_task: task)
      vol_login!(volunteer)
      get volunteer_task_requests_path
      expect(ivar(:@pending_volunteer_task_requests)).to contain_exactly(mine)
      expect(ivar(:@pending_volunteer_task_requests)).not_to include(theirs)
      expect([ivar(:@total_count), ivar(:@pending_count), ivar(:@processed_count)]).to eq([2, 1, 1])
    end

    it "shows staff every request" do
      create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
      create(:volunteer_task_request, :rejected, user: other_volunteer, volunteer_task: task)
      vol_login!(create(:user, :staff))
      get volunteer_task_requests_path
      expect([ivar(:@total_count), ivar(:@pending_count), ivar(:@processed_count)]).to eq([2, 1, 1])
    end

    it "picks the active tab from params (default pending; processed when page_processed is given)" do
      vol_login!(volunteer)
      get volunteer_task_requests_path
      expect(ivar(:@active_tab)).to eq("pending")
      get volunteer_task_requests_path(page_processed: 1)
      expect(ivar(:@active_tab)).to eq("processed")
      get volunteer_task_requests_path(tab: "anything")
      expect(ivar(:@active_tab)).to eq("anything")
    end

    it "filters the pending list by search term (volunteer name, task title or space)" do
      match = create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
      other_task = create(:volunteer_task, title: "zzz")
      create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: other_task)
      vol_login!(volunteer)
      get volunteer_task_requests_path(search_pending: "TOUR")
      expect(ivar(:@pending_volunteer_task_requests)).to contain_exactly(match)
    end
  end

  describe "requests of a deleted account" do
    let(:gone) do
      create(:user, :volunteer_with_volunteer_program, name: "Gone Helper", username: "gonehelper")
    end
    let!(:pending) { create(:volunteer_task_request, :not_processed, user: gone, volunteer_task: task) }
    let!(:processed) { create(:volunteer_task_request, :approved, user: gone, volunteer_task: task) }

    before do
      gone.update_columns(deleted: true)
      vol_login!(create(:user, :staff))
    end

    def rows(pane)
      Nokogiri::HTML(response.body).css("#{pane} tbody tr")
    end

    it "lists them for staff, marked, without a profile link, and able to be answered" do
      get volunteer_task_requests_path

      %w[#pending-pane #processed-pane].each do |pane|
        expect(rows(pane).size).to eq(1)
        expect(rows(pane).text.squish).to include("Gone Helper (deleted account)", "@gonehelper")
        expect(rows(pane).css("a[href$='/gonehelper']")).to be_empty
      end
      expect(rows("#pending-pane").css("form").size).to eq(2)
      expect(response.body).to include(CGI.escapeHTML(
        I18n.t("confirmations.volunteer_tasks.deny_request", name: "Gone Helper (deleted account)")))
    end

    it "keeps the name and the profile link of a live account" do
      gone.update_columns(deleted: false)

      get volunteer_task_requests_path

      expect(rows("#pending-pane").css("a[href$='/gonehelper']").text.strip).to eq("Gone Helper")
    end

    it "finds them by name in both searches" do
      get search_pending_volunteer_task_requests_path(search_pending: "gone help")
      expect(response.body).to include("Gone Helper (deleted account)")
      get search_processed_volunteer_task_requests_path(search_processed: "gonehelper")
      expect(response.body).to include("Gone Helper (deleted account)")
    end
  end

  describe "GET search_pending / search_processed (partials)",
    mutant_expression: [
      "VolunteerTaskRequestsController#search_pending",
      "VolunteerTaskRequestsController#search_processed",
    ] do
    it "renders the pending partial scoped to the user and the processed partial likewise" do
      create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
      create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)
      vol_login!(volunteer)
      get search_pending_volunteer_task_requests_path(search_pending: "tour")
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<html")
      expect(ivar(:@pending_volunteer_task_requests).size).to eq(1)
      get search_processed_volunteer_task_requests_path(search_processed: "nomatch")
      expect(response).to have_http_status(:ok)
      expect(ivar(:@processed_volunteer_task_requests)).to be_empty
    end

    it "sends a guest to login from both partials" do
      get search_pending_volunteer_task_requests_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_task_requests/search_pending"))
      get search_processed_volunteer_task_requests_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_task_requests/search_processed"))
    end

    it "sends a regular user away from both partials" do
      vol_sign_in_as(:regular)
      get search_pending_volunteer_task_requests_path
      expect(response).to redirect_to(root_path)
      get search_processed_volunteer_task_requests_path
      expect(response).to redirect_to(root_path)
    end
  end

  # The search results are answered without the page around them and replace one list of the page, so their
  # page links must lead back to the page.
  describe "page links of a searched list",
    mutant_expression: ["VolunteerTaskRequestsController#paginate_list", "VolunteerTaskRequestsController#index"] do
    before { vol_login!(create(:user, :staff)) }

    def requests!(count, title, approval)
      Array.new(count) do |i|
        create(:volunteer_task_request, user: volunteer, approval: approval,
          volunteer_task: create(:volunteer_task, title: "#{title} #{i}"))
      end
    end

    def page
      Nokogiri::HTML(response.body)
    end

    def rows(list)
      page.css("#{list} tbody tr").size
    end

    def follow_page_two(key)
      link = page.css("a[href*='#{key}=2']").first
      expect(link).to be_present
      expect(URI.parse(link["href"]).path).to eq(volunteer_task_requests_path)
      get link["href"]
    end

    { "pending" => nil, "processed" => true }.each do |tab, approval|
      it "shows page two of the searched #{tab} list on the page, on its tab, with the search applied and typed in" do
        requests!(16, "Sweeping", approval)
        requests!(1, "Painting", approval)
        get public_send(:"search_#{tab}_volunteer_task_requests_path", "search_#{tab}": "sweeping")

        follow_page_two("page_#{tab}")

        expect(response).to have_http_status(:ok)
        expect(page.at_css("##{tab}-pane")["class"].split).to include("active")
        expect(page.at_css("##{tab}-tab")["class"].split).to include("active")
        expect(page.at_css("input#search_#{tab}")["value"]).to eq("sweeping")
        expect(rows("##{tab}-pane")).to eq(1)
        expect(page.at_css("##{tab}-pane tbody").text).to match(/sweeping/i)
      end
    end

    it "stays on the pending tab from a page that had been on page two of the processed list" do
      requests!(16, "Sweeping", nil)
      requests!(16, "Painting", true)
      get volunteer_task_requests_path(page_processed: 2)

      follow_page_two("page_pending")

      expect(page.at_css("#pending-pane")["class"].split).to include("active")
      expect(rows("#pending-pane")).to eq(1)
      expect(rows("#processed-pane")).to eq(1)
    end

    it "leaves both search fields empty without a search" do
      get volunteer_task_requests_path

      fields = page.css("input#search_pending, input#search_processed")
      expect(fields.map { |field| field["value"].to_s }).to eq(["", ""])
    end
  end

  describe "POST /volunteer_task_requests/create_request",
    mutant_expression: "VolunteerTaskRequestsController#create_request" do
    def assign!(user, to: task)
      create(:volunteer_task_join, :active, volunteer_task: to, user: user)
    end

    def request!(id = task.id, headers: {})
      perform_enqueued_jobs { post create_request_volunteer_task_requests_path(id: id), headers: headers }
    end

    it "creates nothing on a plain GET" do
      assign!(volunteer)
      vol_login!(volunteer)
      expect { get "/volunteer_task_requests/create_request", params: { id: task.id } }.not_to change(VolunteerTaskRequest, :count)
    end

    it "gives the reason when the request cannot be saved" do
      assign!(volunteer)
      vol_login!(volunteer)
      allow_any_instance_of(VolunteerTaskRequest).to receive(:save) { |r| r.errors.add(:base, "Task is closed") && false }
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
      expect(flash[:alert]).to eq("Your request for this task was not sent. Task is closed")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "creates a pending request, redirects back with a notice, emails the requester with staff bcc'd" do
      assign!(volunteer)
      vol_login!(volunteer)
      expect { request!(headers: { "HTTP_REFERER" => volunteer_task_url(task) }) }
        .to change(VolunteerTaskRequest, :count).by(1)
      expect(response).to redirect_to(volunteer_task_url(task))
      expect(flash[:notice]).to eq("You've sent a request. No further action is needed.")
      req = VolunteerTaskRequest.last
      expect([req.user_id, req.volunteer_task_id, req.approval]).to eq([volunteer.id, task.id, nil])
      expect(vol_deliveries.size).to eq(1)
      mail = vol_deliveries.first
      expect(mail.to).to eq([volunteer.email])
      expect(mail.bcc).to eq(["volunteer@makerepo.com"])
      expect(mail.subject).to eq("New Request for task: Tour guide")
    end

    it "shows the success page for a saved request when the mail server refuses the mail" do
      assign!(volunteer)
      vol_login!(volunteer)
      expect { with_failing_mail_server { post create_request_volunteer_task_requests_path(id: task.id) } }
        .to change(VolunteerTaskRequest, :count).by(1)
      expect(flash[:notice]).to eq("You've sent a request. No further action is needed.")
      perform_enqueued_jobs
      expect(vol_deliveries.map(&:to)).to eq([[volunteer.email]])
    end

    # no second open/approved request per user and task. The status part was dropped: assigned volunteers may still submit after staff mark the task completed
    it "refuses a duplicate pending request and sends no second email" do
      assign!(volunteer)
      vol_login!(volunteer)
      request!
      expect { request! }.not_to change { [VolunteerTaskRequest.count, vol_deliveries.size] }
      expect(flash[:alert]).to eq("You have already sent a request for this task.")
    end

    it "refuses a new request after an approved one" do
      create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)
      assign!(volunteer)
      vol_login!(volunteer)
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
    end

    # the real flow, using the original join after a staff rejection
    it "accepts a new request after a staff rejection, on the original join" do
      join = assign!(volunteer)
      vol_login!(volunteer)
      request!
      vol_login!(create(:user, :staff))
      put update_approval_volunteer_task_requests_path, params: { id: VolunteerTaskRequest.last.id, approval: "false" }
      expect(join.reload.active).to be(true)
      vol_login!(volunteer)
      expect { request! }.to change(VolunteerTaskRequest, :count).by(1)
    end

    it "lets an assigned volunteer submit after staff marked the task completed" do
      task.update!(status: "completed")
      assign!(volunteer)
      vol_login!(volunteer)
      expect { request! }.to change(VolunteerTaskRequest, :count).by(1)
    end

    it "refuses an unassigned user on a completed task" do
      task.update!(status: "completed")
      vol_login!(volunteer)
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
    end

    it "lets two different users each request the same task" do
      assign!(volunteer)
      vol_login!(volunteer)
      request!
      assign!(other_volunteer)
      vol_login!(other_volunteer)
      expect { request! }.to change(VolunteerTaskRequest, :count).by(1)
    end

    it "refuses a user without volunteer access even with an active join" do
      user = create(:user, :regular_user)
      assign!(user)
      vol_login!(user)
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You cannot access this area.")
    end

    # only a user with an active join on the task may file the request
    it "refuses a user who never joined the task and creates nothing" do
      vol_login!(volunteer)
      expect { request! }.not_to change { [VolunteerTaskRequest.count, vol_deliveries.size] }
      expect(flash[:alert]).to eq("You must be assigned to this task to submit it.")
    end

    it "refuses a user whose join has ended" do
      %i[completed left not_active].each { |trait| create(:volunteer_task_join, trait, volunteer_task: task, user: volunteer) }
      vol_login!(volunteer)
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
    end

    it "refuses a user who is joined to a different task only" do
      assign!(volunteer, to: create(:volunteer_task))
      vol_login!(volunteer)
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
    end

    it "refuses unassigned staff" do
      vol_login!(create(:user, :staff))
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
    end

    it "lets assigned staff file the request" do
      staff = create(:user, :staff)
      create(:volunteer_task_join, :active_not_volunteer, volunteer_task: task, user: staff)
      vol_login!(staff)
      expect { request! }.to change(VolunteerTaskRequest, :count).by(1)
    end

    # a guest is sent to login and nothing is persisted
    it "redirects a guest to login without storing an orphan request" do
      expect { request! }.not_to change(VolunteerTaskRequest, :count)
      expect(response).to redirect_to(login_path)
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "404s for a nonexistent task and creates nothing" do
      assign!(volunteer)
      vol_login!(volunteer)
      expect { request!(999_999) }.not_to change(VolunteerTaskRequest, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PUT /volunteer_task_requests/update_approval",
    mutant_expression: "VolunteerTaskRequestsController#update_approval" do
    let!(:req) { create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task) }

    def approve!(approval, id: req.id)
      perform_enqueued_jobs { put update_approval_volunteer_task_requests_path, params: { id: id, approval: approval } }
    end

    it "leaves the request undecided, pays nothing and sends no mail when the hours row is refused" do
      vol_login!(create(:user, :staff))
      allow(VolunteerHour).to receive(:create_volunteer_hour_from_approval).and_return(VolunteerHour.new)
      expect { approve!("true") }.not_to(change { [CcMoney.count, VolunteerHour.count] })
      expect(response).to redirect_to(volunteer_task_requests_path)
      expect(flash[:alert]).to start_with("The task request was not updated.")
      expect(req.reload.approval).to be_nil
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    %i[staff admin].each do |role|
      it "refuses a #{role} approving their own request: no money, no hours, no mail, status unchanged" do
        user = create(:user, role)
        own = create(:volunteer_task_request, :not_processed, user: user, volunteer_task: task)
        vol_login!(user)
        expect { approve!("true", id: own.id) }.not_to change { [CcMoney.count, VolunteerHour.count] }
        expect(response).to redirect_to(volunteer_task_requests_path)
        expect(flash[:alert]).to eq("You cannot approve your own task request; someone else must approve it.")
        expect(own.reload.approval).to be_nil
        perform_enqueued_jobs
        expect(vol_deliveries).to be_empty
      end

      %w[1 on yes TRUE t].each do |value|
        it "refuses a #{role} approving their own request spelled #{value.inspect}, and pays nothing" do
          user = create(:user, role)
          own = create(:volunteer_task_request, :not_processed, user: user, volunteer_task: task)
          vol_login!(user)
          expect { approve!(value, id: own.id) }.not_to change { [CcMoney.count, VolunteerHour.count] }
          expect(own.reload.approval).to be_nil
        end
      end

      it "lets a #{role} decline their own request" do
        user = create(:user, role)
        own = create(:volunteer_task_request, :not_processed, user: user, volunteer_task: task)
        vol_login!(user)
        approve!("false", id: own.id)
        expect(own.reload.approval).to be(false)
      end
    end

    context "approving as staff" do
      let(:staff) { create(:user, :staff) }

      before { vol_login!(staff) }

      it "dates the created hour with the completion request's created_at, not the approval time" do
        reported = Time.zone.parse("2026-02-10 14:00")
        req.update_columns(created_at: reported)
        approve!("true")
        expect(VolunteerHour.last.date_of_task).to eq(reported)
      end

      it "approves, completes the join, creates CC money + approved hours, updates the wallet and emails the requester" do
        join = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
        approve!("true")
        expect(response).to redirect_to(volunteer_task_requests_path)
        expect(flash[:notice]).to eq("Task request updated")
        expect(req.reload.approval).to be(true)
        expect(join.reload).to have_attributes(active: false, state: "completed", state_changed_by_id: staff.id)
        expect(join.state_changed_at).to be_within(1.minute).of(Time.current)

        money = CcMoney.last
        expect([money.user_id, money.volunteer_task_id, money.cc]).to eq([volunteer.id, task.id, 12])
        expect(volunteer.reload.get_total_cc).to eq(12)
        expect(volunteer.wallet).to eq(1000) # the stored column is not written
        hour = VolunteerHour.last
        expect([hour.user_id, hour.volunteer_task_id, hour.total_time, hour.approval]).to eq([volunteer.id, task.id, 3.5, true])

        expect(vol_deliveries.map { |m| [m.to, m.subject] }).to eq(
          [[[volunteer.email], "Your request was updated: Tour guide"]]
        )
      end

      it "shows the success page for a saved approval when the mail server refuses the mail" do
        create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
        with_failing_mail_server do
          put update_approval_volunteer_task_requests_path, params: { id: req.id, approval: "true" }
        end
        expect(flash[:notice]).to eq("Task request updated")
        expect(req.reload.approval).to be(true)
        perform_enqueued_jobs
        expect(vol_deliveries.map(&:subject)).to eq(["Your request was updated: Tour guide"])
      end

      it "rejects: marks approval false, keeps the join active so the volunteer can resubmit, awards nothing, still emails" do
        join = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
        expect { approve!("false") }.not_to change { [CcMoney.count, VolunteerHour.count] }
        expect(req.reload.approval).to be(false)
        expect(join.reload).to have_attributes(active: true, state: "joined", state_changed_by_id: nil)
        expect(vol_deliveries.map(&:subject)).to eq(["Your request was updated: Tour guide"])
      end

      it "approves and pays when the join ended after the lookup, leaving that join as it is" do
        join = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
        allow_any_instance_of(VolunteerTaskJoin).to receive(:with_lock).and_wrap_original do |original, *args, &block|
          VolunteerTaskJoin.where(id: original.receiver.id).update_all(state: "left", active: false)
          original.call(*args, &block)
        end
        expect { approve!("true") }.to change(CcMoney, :count).by(1).and change(VolunteerHour, :count).by(1)
        expect(req.reload.approval).to be(true)
        expect(join.reload).to have_attributes(state: "left", state_changed_by_id: nil)
      end

      it "leaves a join that already ended as it was" do
        join = create(:volunteer_task_join, :left, volunteer_task: task, user: volunteer)
        expect { approve!("true") }.not_to(change { join.reload.attributes })
        expect(req.reload.approval).to be(true)
      end

      # approving an already-approved request is a no-op (no second award, no second email)
      it "awards CC money and hours only once when approved twice" do
        approve!("true")
        expect { approve!("true") }.not_to change { [CcMoney.count, VolunteerHour.count, vol_deliveries.size] }
        expect(volunteer.reload.get_total_cc).to eq(12)
        expect(flash[:notice]).to eq("Task request was already approved")
        expect(response).to redirect_to(volunteer_task_requests_path)
        expect(vol_deliveries.size).to eq(1)
      end

      # the award is paid at most once per user and task, whatever the approval history
      it "pays only once for approve -> reject -> approve" do
        approve!("true")
        approve!("false")
        expect { approve!("true") }.not_to change { [CcMoney.count, VolunteerHour.count] }
        expect(req.reload.approval).to be(true)
        expect(volunteer.reload.get_total_cc).to eq(12)
        expect(volunteer.get_total_hours).to eq(3.5)
      end

      it "pays only once for approve -> unprocessed -> approve" do
        approve!("true")
        put update_approval_volunteer_task_requests_path, params: { id: req.id }
        expect(req.reload.approval).to be_nil
        expect { approve!("true") }.not_to change { [CcMoney.count, VolunteerHour.count] }
      end

      it "takes the row lock while approving" do
        expect_any_instance_of(VolunteerTaskRequest).to receive(:with_lock).and_call_original
        approve!("true")
        expect(CcMoney.count).to eq(1)
      end

      it "treats a missing approval param as 'unprocessed': keeps the join and sends no mail as nothing changed" do
        join = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
        perform_enqueued_jobs { put update_approval_volunteer_task_requests_path, params: { id: req.id } }
        expect(req.reload.approval).to be_nil
        expect(join.reload.state).to eq("joined")
        expect(flash[:notice]).to eq("Task request was not changed")
        expect(response).to redirect_to(volunteer_task_requests_path)
        perform_enqueued_jobs
        expect(vol_deliveries).to be_empty
      end

      it "mails once when the approval changes and not again when the same value is sent repeatedly" do
        approve!("false")
        expect(vol_deliveries.size).to eq(1)
        expect { approve!("false") }.not_to change { vol_deliveries.size }
        expect(flash[:notice]).to eq("Task request was not changed")
        approve!("true")
        expect(vol_deliveries.size).to eq(2)
      end

      it "gives the reason when the update is refused, and sends no mail" do
        allow_any_instance_of(VolunteerTaskRequest).to receive(:update) { |r| r.errors.add(:base, "Already closed") && false }
        approve!("true")
        expect(flash[:alert]).to eq("The task request was not updated. Already closed")
        expect(response).to redirect_to(volunteer_task_requests_path)
        perform_enqueued_jobs
        expect(vol_deliveries).to be_empty
      end

      it "404s for a missing request" do
        approve!("true", id: 999_999)
        expect(response).to have_http_status(:not_found)
      end
    end

    # update_approval requires sign-in and staff/admin
    {
      "the requesting volunteer" => ->(ex) { ex.volunteer },
      "another volunteer" => ->(ex) { ex.other_volunteer },
      "a regular user" => ->(_ex) { FactoryBot.create(:user, :regular_user) }
    }.each do |who, user|
      it "refuses #{who} and awards nothing" do
        vol_login!(user.call(self))
        expect { approve!("true") }.not_to change { [CcMoney.count, VolunteerHour.count] }
        expect(req.reload.approval).to be_nil
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        perform_enqueued_jobs
        expect(vol_deliveries).to be_empty
      end
    end

    it "redirects a GUEST to login and awards nothing" do
      expect { approve!("true") }.not_to change { [CcMoney.count, VolunteerHour.count] }
      expect(req.reload.approval).to be_nil
      expect(response).to redirect_to(login_path)
    end

    it "lets an admin approve" do
      vol_login!(create(:user, :admin))
      expect { approve!("true") }.to change(CcMoney, :count).by(1).and change(VolunteerHour, :count).by(1)
      expect(req.reload.approval).to be(true)
    end

    it "approves a deleted account's request as any other: hours and CC money paid, nobody mailed" do
      join = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
      volunteer.update_columns(deleted: true)
      vol_login!(create(:user, :staff))

      expect { approve!("true") }.to change(CcMoney, :count).by(1).and change(VolunteerHour, :count).by(1)

      expect(response).to redirect_to(volunteer_task_requests_path)
      expect(flash[:notice]).to eq("Task request updated")
      expect(req.reload.approval).to be(true)
      expect(join.reload).to have_attributes(active: false, state: "completed")
      expect([CcMoney.last.user_id, CcMoney.last.cc]).to eq([volunteer.id, 12])
      expect(VolunteerHour.last).to have_attributes(user_id: volunteer.id, total_time: 3.5, approval: true)
      expect(vol_deliveries).to be_empty
    end

    it "rejects a deleted account's request: nothing paid, nobody mailed" do
      volunteer.update_columns(deleted: true)
      vol_login!(create(:user, :staff))

      expect { approve!("false") }.not_to(change { [CcMoney.count, VolunteerHour.count] })

      expect(req.reload.approval).to be(false)
      expect(vol_deliveries).to be_empty
    end

    it "500s for an orphan request (no user)" do
      vol_login!(create(:user, :staff))
      orphan = VolunteerTaskRequest.create!(volunteer_task: task)
      approve!("true", id: orphan.id)
      expect(response).to have_http_status(:internal_server_error)
    end
  end
end
