# frozen_string_literal: true

require "rails_helper"

# Where each SubSpaceBookingController action sends the browser, what it
# stores and what it mails, for the answers the other booking specs only
# check by their flash: refusals, empty selections, repeated or single ids,
# missing parameters, and rooms that are blank or absent.

RSpec.describe "Sub space booking outcomes",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController*" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
    ActionMailer::Base.deliveries.clear
  end

  let(:space) { create(:space) }
  let(:subspace) { create(:sub_space, space: space) }
  let(:booker) { create(:user, :regular_user, booking_approval: true) }
  let(:staff) { create(:user, :staff, booking_approval: true) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:admin_tab) { sub_space_booking_index_path(anchor: "booking-admin-tab") }

  def log_in!(account)
    post login_authentication_path,
         params: { username_email: account.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def booking(status, owner: booker, day: 3, **attrs)
    row = create(:sub_space_booking,
                 { sub_space: subspace, user: owner,
                   start_time: DateTime.parse("2027-04-0#{day} 10:00"),
                   end_time: DateTime.parse("2027-04-0#{day} 11:00") }.merge(attrs))
    row.change_status!(status)
    row
  end

  def access_request(user, status: "pending")
    UserBookingApproval.create!(user: user, identity: "Other", status: status,
                                staff: (admin if status == "approved"),
                                comments: "c", date: Date.new(2027, 1, 1))
  end

  def applicant
    create(:user, :regular_user, booking_approval: false)
  end

  describe "approve and decline a booking that is no longer pending",
    mutant_expression: ["SubSpaceBookingController#approve", "SubSpaceBookingController#decline"] do
    before { log_in!(staff) }

    it "approve sends the staff member back to the admin tab with the room named" do
      row = booking(@declined_status)
      put sub_space_booking_approve_path(sub_space_booking_id: row.id)

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("Booking for #{subspace.name} is no longer pending.")
    end

    it "decline sends the staff member back to the admin tab with the room named" do
      row = booking(@approved_status)
      put sub_space_booking_decline_path(sub_space_booking_id: row.id)

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("Booking for #{subspace.name} is no longer pending.")
      expect(row.reload.booking_status_id).to eq(@approved_status.id)
    end
  end

  describe "approve_access", mutant_expression: "SubSpaceBookingController#approve_access" do
    before { log_in!(admin) }

    it "sends the admin back to the admin tab when the user already has access" do
      holder = create(:user, :regular_user, booking_approval: true)
      access_request(holder, status: "approved")
      put approve_access_sub_space_booking_index_path, params: { user_id: holder.id }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:notice]).to eq("#{holder.name} already has booking access.")
    end

    it "answers 404 when neither a request nor a user is named" do
      put approve_access_sub_space_booking_index_path

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "deny_access", mutant_expression: "SubSpaceBookingController#deny_access" do
    before { log_in!(admin) }

    it "sends the admin back to the admin tab when the decision cannot be saved" do
      row = access_request(applicant)
      put deny_access_sub_space_booking_index_path, params: { id: row.id, reason: "x" * 1001 }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to start_with("Failed to decline or revoke: Reason")
      expect(row.reload.status).to eq("pending")
    end

    it "answers 404 when no request is named" do
      put deny_access_sub_space_booking_index_path

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "bulk_approve_access", :perform_jobs, mutant_expression: "SubSpaceBookingController#bulk_approve_access" do
    before { log_in!(admin) }

    it "sends the admin back to the admin tab with the selection alert when nothing is selected" do
      put bulk_approve_access_sub_space_booking_index_path

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("No approvals selected.")
      expect(flash[:notice]).to be_nil
    end

    it "treats an empty selection field as nothing selected" do
      put bulk_approve_access_sub_space_booking_index_path, params: { user_booking_approval_ids: "" }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("No approvals selected.")
    end

    it "sends the admin back to the admin tab after approving" do
      row = access_request(applicant)
      put bulk_approve_access_sub_space_booking_index_path, params: { user_booking_approval_ids: [row.id] }

      expect(response).to redirect_to(admin_tab)
      expect(row.reload.status).to eq("approved")
    end

    it "counts a request selected twice once, so nothing is reported skipped" do
      row = access_request(applicant)
      put bulk_approve_access_sub_space_booking_index_path,
          params: { user_booking_approval_ids: [row.id, row.id] }

      expect(flash[:notice]).to eq("All selected access requests approved successfully.")
      expect(flash[:alert]).to be_nil
      expect(ActionMailer::Base.deliveries.size).to eq(1)
    end

    it "approves a single request sent as one id rather than a list" do
      row = access_request(applicant)
      put bulk_approve_access_sub_space_booking_index_path, params: { user_booking_approval_ids: row.id }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:notice]).to eq("All selected access requests approved successfully.")
      expect(row.reload.status).to eq("approved")
    end
  end

  describe "bulk_approve_decline", :perform_jobs, mutant_expression: "SubSpaceBookingController#bulk_approve_decline" do
    before { log_in!(staff) }

    it "sends the staff member back to the admin tab when nothing is selected" do
      put bulk_approve_decline_sub_space_booking_index_path, params: { bulk_status: "approve" }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("No bookings selected.")
    end

    it "treats an empty selection field as nothing selected" do
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: "", bulk_status: "approve" }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("No bookings selected.")
    end

    it "refuses a selection sent without a decision and changes nothing" do
      row = booking(@pending_status)
      put bulk_approve_decline_sub_space_booking_index_path, params: { sub_space_booking_ids: [row.id] }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("Choose Approve or Decline for the selected bookings, then submit again.")
      expect(row.reload.booking_status_id).to eq(@pending_status.id)
    end

    it "sends the staff member back to the admin tab for an unknown decision" do
      row = booking(@pending_status)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [row.id], bulk_status: "maybe" }

      expect(response).to redirect_to(admin_tab)
      expect(row.reload.booking_status_id).to eq(@pending_status.id)
    end

    it "mails each booker that the booking was approved" do
      row = booking(@pending_status)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [row.id], bulk_status: "approve" }

      expect(ActionMailer::Base.deliveries.map { |mail| [mail.to, mail.subject] })
        .to eq([[[booker.email], "Booking approved"]])
    end

    it "counts a booking selected twice once, so nothing is reported skipped" do
      row = booking(@pending_status)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [row.id, row.id], bulk_status: "decline" }

      expect(flash[:notice]).to eq("Bookings declined successfully.")
      expect(flash[:alert]).to be_nil
    end

    it "declines a single booking sent as one id rather than a list" do
      row = booking(@pending_status)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: row.id, bulk_status: "decline" }

      expect(response).to redirect_to(admin_tab)
      expect(row.reload.booking_status_id).to eq(@declined_status.id)
    end
  end

  describe "publish",
           mutant_expression: ["SubSpaceBookingController#publish", "SubSpaceBookingController#visibility_notice"] do
    it "sends the admin back to the admin tab" do
      log_in!(admin)
      row = booking(@approved_status)
      put sub_space_booking_publish_path(sub_space_booking_id: row.id)

      expect(response).to redirect_to(admin_tab)
      expect(row.reload.public).to be(true)
    end

    it "says why, and does not say it was made public, when the booking does not save" do
      log_in!(admin)
      row = booking(@approved_status)
      row.update_column(:name, "")
      put sub_space_booking_publish_path(sub_space_booking_id: row.id), params: { public: "true" }

      expect(response).to redirect_to(admin_tab)
      expect(flash[:alert]).to eq("Name This field is required.")
      expect(flash[:notice]).to be_nil
      expect(row.reload.public).to be(false)
    end

    it "reads a blank value as none sent, which asks for the other visibility" do
      log_in!(admin)
      row = booking(@approved_status)

      put sub_space_booking_publish_path(sub_space_booking_id: row.id), params: { public: "" }
      expect(row.reload.public).to be(true)
      expect(flash[:notice]).to eq("Booking made public successfully.")

      put sub_space_booking_publish_path(sub_space_booking_id: row.id), params: { public: "" }
      expect(row.reload.public).to be(false)
      expect(flash[:notice]).to eq("Booking made private successfully.")
    end

    it "keeps a booking private that is asked to be, as a JSON false too" do
      log_in!(admin)
      row = booking(@approved_status)
      put sub_space_booking_publish_path(sub_space_booking_id: row.id), params: { public: false }, as: :json

      expect(row.reload.public).to be(false)
    end
  end

  describe "a deleted booker's name in the admin lists" do
    it "has no link colour, as it is not a link" do
      gone = create(:user, :regular_user, name: "Gone Booker", booking_approval: true)
      [@pending_status, @approved_status, @declined_status].each_with_index do |status, index|
        booking(status, owner: gone, day: index + 1)
        booking(status, owner: gone, day: index + 1,
                        start_time: DateTime.parse("2020-04-0#{index + 1} 10:00"),
                        end_time: DateTime.parse("2020-04-0#{index + 1} 11:00"))
      end
      User.where(id: gone.id).update_all(deleted: true)
      log_in!(admin)

      get sub_space_booking_index_path

      names = Nokogiri::HTML(response.body).css("#booking-admin-tab td span")
                      .select { |span| span.text == "Gone Booker (deleted account)" }
      expect(names.size).to eq(6)
      expect(names.flat_map(&:classes)).not_to include("text-primary")
    end

    it "keeps the link colour on a live booker's name" do
      booking(@approved_status)
      log_in!(admin)

      get sub_space_booking_index_path

      link = Nokogiri::HTML(response.body).at_css("#booking-admin-tab a[href='#{user_path(booker.username)}']")
      expect(link.classes).to include("text-decoration-none", "text-primary")
    end
  end

  describe "delete_remaining_recurring", mutant_expression: "SubSpaceBookingController#delete_remaining_recurring" do
    before { log_in!(booker) }

    it "sends the owner back to the bookings tab for a booking outside any series" do
      row = booking(@approved_status)
      delete delete_remaining_recurring_sub_space_booking_path(row.id)

      expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-tab"))
      expect(flash[:notice]).to eq("Booking is not attached to a recurring booking.")
      expect(SubSpaceBooking.exists?(row.id)).to be(true)
    end

    it "keeps later bookings that belong to another series or to none" do
      series = RecurringBooking.create!
      first = booking(@approved_status, recurring_booking: series)
      other_series = booking(@approved_status, day: 5, recurring_booking: RecurringBooking.create!)
      single = booking(@approved_status, day: 6, owner: create(:user, :regular_user, booking_approval: true))
      delete delete_remaining_recurring_sub_space_booking_path(first.id)

      expect(SubSpaceBooking.exists?(first.id)).to be(false)
      expect(SubSpaceBooking.where(id: [other_series.id, single.id]).count).to eq(2)
    end
  end

  describe "bookings feed", mutant_expression: "SubSpaceBookingController#bookings" do
    before { log_in!(booker) }

    # A row written without validations, as an older room-less row would be stored.
    def roomless_booking
      row = build(:sub_space_booking, sub_space: nil, user: booker,
                                      start_time: DateTime.parse("2027-04-03 10:00"),
                                      end_time: DateTime.parse("2027-04-03 11:00"))
      row.save!(validate: false)
      row.change_status!(@approved_status)
    end

    it "lists nothing when no room is given, not even a booking that has no room" do
      roomless_booking
      get bookings_sub_space_booking_index_path

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
    end

    it "lists nothing for a blank room" do
      roomless_booking
      get bookings_sub_space_booking_index_path, params: { room: "" }

      expect(response.parsed_body).to eq([])
    end
  end

  describe "index", mutant_expression: "SubSpaceBookingController#index" do
    it "shows the page when the room parameter is blank" do
      log_in!(booker)
      get sub_space_booking_index_path, params: { room: "" }

      expect(response).to have_http_status(:ok)
    end

    it "lists the user's own bookings with the latest start first" do
      booking(@approved_status, day: 3, name: "Earlier booking")
      booking(@approved_status, day: 5, name: "Later booking")
      log_in!(booker)
      get sub_space_booking_index_path

      names = response.body.scan(%r{<strong>((?:Earlier|Later) booking)</strong>}).flatten
      expect(names).to eq(["Later booking", "Earlier booking"])
    end
  end

  # No group of its own: get_sub_space_booking keeps every class-level example.
  describe "get_sub_space_booking" do
    it "answers 404 when no booking is named" do
      log_in!(staff)
      get get_sub_space_booking_sub_space_booking_index_path

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "request_access", mutant_expression: "SubSpaceBookingController#request_access" do
    it "stores the reason given and sends the requester home" do
      requester = applicant
      log_in!(requester)
      put request_access_sub_space_booking_index_path, params: { comments: "Room for my capstone", identity: "GNG" }

      expect(response).to redirect_to(root_path)
      expect(requester.user_booking_approvals.pluck(:comments, :status)).to eq([["Room for my capstone", "pending"]])
    end
  end

  describe "users", mutant_expression: "SubSpaceBookingController#users" do
    it "lists matching users by name, whatever order they were created in" do
      zed = create(:user, :regular_user, name: "Zed Needle")
      abe = create(:user, :regular_user, name: "Abe Needle")
      log_in!(staff)
      get users_sub_space_booking_index_path, params: { query: "Needle" }

      expect(response.parsed_body).to eq([{ "id" => abe.id, "name" => "Abe Needle" },
                                          { "id" => zed.id, "name" => "Zed Needle" }])
    end
  end

  describe "create", mutant_expression: "SubSpaceBookingController#create" do
    it "refuses a series whose first start is missing with the start time error" do
      log_in!(booker)
      post sub_space_booking_index_path, as: :json,
           params: { sub_space_booking: {
             sub_space_id: subspace.id, start_time: "", end_time: "2027-03-03 11:00",
             name: "NoStart", description: "D", recurring: true,
             recurring_frequency: "weekly", recurring_end: "2027-03-17"
           } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"]).to include(a_string_starting_with("Start time"))
      expect(SubSpaceBooking.where(name: "NoStart")).to be_empty
    end
  end
end
