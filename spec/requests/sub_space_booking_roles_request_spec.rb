# frozen_string_literal: true

require "rails_helper"

# Chunk 11 gap-closer for SubSpaceBookingController: the guest / regular /
# staff / admin role matrix for every action the first characterization pass
# left untested, and the CSRF probe.
#
# The controller's gates (sub_space_booking_controller.rb:3-17):
#   user_account          every action (guests are redirected to the login page)
#   ensure_staff          approve, decline, approve_access, bulk_approve_access,
#                         deny_access, users, get_sub_space_booking
#   user_admin            publish
#   user_booking_belongs  delete, edit, update   (owner OR admin; staff is NOT enough)
#   inline owner/admin    delete_remaining_recurring
#   ensure_staff          bulk_approve_decline
# `current_user` never returns nil (it falls back to User.new), so a guest
# always reaches the role gates, never `user_account`.

RSpec.describe "Sub space booking role matrix",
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
  let(:owner) { create(:user, :regular_user, booking_approval: true) }

  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  # Signs in a user of the given role (or nobody for :guest) and returns it.
  def sign_in_as(role)
    return nil if role == :guest

    trait = { regular: :regular_user, staff: :staff, admin: :admin }.fetch(role)
    user = create(:user, trait, booking_approval: true)
    log_in!(user)
    user
  end

  def status_name(booking)
    booking.reload.booking_status.name
  end

  def pending_booking(user = owner, **attrs)
    booking = create(:sub_space_booking,
                     { sub_space: subspace, user: user,
                       start_time: DateTime.parse("2027-04-03 10:00"),
                       end_time: DateTime.parse("2027-04-03 11:00") }.merge(attrs))
    booking.change_status!(@pending_status)
    booking
  end

  def uba_for(user, approved: false, identity: "Other")
    UserBookingApproval.create!(user: user, identity: identity, status: (approved ? "approved" : "pending"),
                                comments: "please", date: Date.new(2027, 1, 1))
  end

  let(:staff_only_alert) { "You don't have access to that page." }
  let(:owner_alert) { "You must be the owner of this booking or an admin to delete it." }

  # Guests are redirected to the login page by the user_account gate;
  # signed-in users without the role are bounced to root with the gate's alert
  # (the staff gate's is the shared no-access message).
  def expect_bounced(role, alert)
    if role == :guest
      expect_bounced_to_login
    else
      expect_bounced_to_root(alert)
    end
  end

  def expect_bounced_to_login
    expect(response).to redirect_to(login_path)
    expect(flash[:alert]).to eq("You must be logged in to view this page.")
  end

  def expect_bounced_to_root(alert)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(alert)
  end

  # ---------------------------------------------------------------- staff gate

  describe "actions behind the staff gate",
    mutant_expression: [
      "SubSpaceBookingController#approve",
      "SubSpaceBookingController#decline",
      "SubSpaceBookingController#approve_access",
      "SubSpaceBookingController#deny_access",
      "SubSpaceBookingController#bulk_approve_access",
      "SubSpaceBookingController#get_sub_space_booking",
      "SubSpaceBookingController#users",
      "SubSpaceBookingController#bulk_approve_decline",
      "SubSpaceBookingController#publish",
    ] do
    %i[guest regular].each do |role|
      context "as a #{role}" do
        it "approve is bounced and the booking stays Pending" do
          booking = pending_booking
          sign_in_as(role)
          put sub_space_booking_approve_path(sub_space_booking_id: booking.id)
          expect_bounced(role, staff_only_alert)
          expect(status_name(booking)).to eq("Pending")
          expect(booking.approved_at).to be_nil
        end

        it "decline is bounced and the booking stays Pending" do
          booking = pending_booking
          sign_in_as(role)
          put sub_space_booking_decline_path(sub_space_booking_id: booking.id)
          expect_bounced(role, staff_only_alert)
          expect(status_name(booking)).to eq("Pending")
        end

        it "approve_access is bounced and grants nothing" do
          applicant = create(:user, :regular_user, booking_approval: false)
          sign_in_as(role)
          put approve_access_sub_space_booking_index_path, params: { user_id: applicant.id }
          expect_bounced(role, staff_only_alert)
          expect(applicant.reload.booking_approval).to be(false)
          expect(UserBookingApproval.where(user: applicant)).to be_empty
        end

        it "deny_access is bounced and keeps the request" do
          applicant = create(:user, :regular_user, booking_approval: true)
          uba = uba_for(applicant, approved: true)
          sign_in_as(role)
          put deny_access_sub_space_booking_index_path, params: { id: uba.id }
          expect_bounced(role, staff_only_alert)
          expect(UserBookingApproval.exists?(uba.id)).to be(true)
          expect(applicant.reload.booking_approval).to be(true)
        end

        it "bulk_approve_access is bounced and approves nothing" do
          applicant = create(:user, :regular_user, booking_approval: false)
          uba = uba_for(applicant)
          sign_in_as(role)
          put bulk_approve_access_sub_space_booking_index_path,
              params: { user_booking_approval_ids: [uba.id] }
          expect_bounced(role, staff_only_alert)
          expect(uba.reload.approved).to be(false)
          expect(applicant.reload.booking_approval).to be(false)
        end

        it "get_sub_space_booking is bounced" do
          booking = pending_booking
          sign_in_as(role)
          get get_sub_space_booking_sub_space_booking_index_path, params: { id: booking.id }
          expect_bounced(role, staff_only_alert)
        end

        it "users is bounced" do
          sign_in_as(role)
          get users_sub_space_booking_index_path
          expect_bounced(role, staff_only_alert)
        end
      end
    end

    %i[staff admin].each do |role|
      context "as #{role}" do
        it "approve flips the booking to Approved, stamps the approver and answers with the admin-tab redirect" do
          booking = pending_booking
          user = sign_in_as(role)
          put sub_space_booking_approve_path(sub_space_booking_id: booking.id)
          expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-admin-tab"))
          expect(status_name(booking)).to eq("Approved")
          expect(booking.approved_by_id).to eq(user.id)
        end

        it "decline flips the booking to Declined, clears the approval stamp and mails the booker once" do
          booking = pending_booking(approved_at: Time.utc(2027, 1, 1, 9), approved_by_id: owner.id)
          sign_in_as(role)
          ActionMailer::Base.deliveries.clear
          perform_enqueued_jobs do
            put sub_space_booking_decline_path(sub_space_booking_id: booking.id)
          end
          expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-admin-tab"))
          expect(status_name(booking)).to eq("Declined")
          expect(booking.approved_at).to be_nil
          expect(booking.approved_by_id).to be_nil
          expect(ActionMailer::Base.deliveries.size).to eq(1)
          mail = ActionMailer::Base.deliveries.last
          expect(mail.to).to eq([owner.email])
          expect(mail.subject).to eq("MakerRepo - Réservation refusée // Booking declined")
          expect(mail.body.encoded).to include("du 03 avril 2027 à 06:00 au 03 avril 2027 à 07:00 a été refusée par un administrateur").and include("on April 03, 2027 06:00 to April 03, 2027 07:00 has been declined by an admin")
        end

        it "declining the same booking twice mails the booker only once" do
          booking = pending_booking
          sign_in_as(role)
          ActionMailer::Base.deliveries.clear
          perform_enqueued_jobs do
            2.times { put sub_space_booking_decline_path(sub_space_booking_id: booking.id) }
          end
          expect(flash[:alert]).to include("no longer pending")
          expect(ActionMailer::Base.deliveries.size).to eq(1)
        end

        it "bulk decline clears the approval stamp and mails each declined booker once" do
          booking = pending_booking(approved_at: Time.utc(2027, 1, 1, 9), approved_by_id: owner.id)
          sign_in_as(role)
          ActionMailer::Base.deliveries.clear
          perform_enqueued_jobs do
            put bulk_approve_decline_sub_space_booking_index_path,
                params: { sub_space_booking_ids: [booking.id, booking.id], bulk_status: "decline" }
          end
          expect(status_name(booking)).to eq("Declined")
          expect(booking.approved_at).to be_nil
          expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[owner.email]])
        end

        it "approve_access with an unknown request id is a 404" do
          sign_in_as(role)
          put approve_access_sub_space_booking_index_path, params: { id: 99_999_999 }
          expect(response).to have_http_status(:not_found)
        end

        it "approve_access by user_id grants access and delivers the accepted mail" do
          applicant = create(:user, :regular_user, booking_approval: false)
          user = sign_in_as(role)
          perform_enqueued_jobs do
            put approve_access_sub_space_booking_index_path, params: { user_id: applicant.id }
          end
          expect(flash[:notice]).to eq("Access granted successfully.")
          expect(applicant.reload.booking_approval).to be(true)
          expect(UserBookingApproval.find_by!(user: applicant).staff_id).to eq(user.id)
          mail = ActionMailer::Base.deliveries.last
          expect(mail.to).to eq([applicant.email])
          expect(mail.subject).to eq("Booking approval request accepted")
        end

        it "deny_access revokes access and keeps the request as revoked" do
          applicant = create(:user, :regular_user, booking_approval: true)
          uba = uba_for(applicant, approved: true)
          sign_in_as(role)
          put deny_access_sub_space_booking_index_path, params: { id: uba.id }
          expect(flash[:notice]).to eq("Booking access revoked successfully.")
          expect(uba.reload.status).to eq("revoked")
          expect(applicant.reload.booking_approval).to be(false)
        end

        it "bulk_approve_access approves the selected requests and delivers one mail each" do
          applicants = 2.times.map { create(:user, :regular_user, booking_approval: false) }
          ubas = applicants.map { |u| uba_for(u) }
          sign_in_as(role)
          perform_enqueued_jobs do
            put bulk_approve_access_sub_space_booking_index_path,
                params: { user_booking_approval_ids: ubas.map(&:id) }
          end
          expect(flash[:notice]).to eq("All selected access requests approved successfully.")
          expect(ubas.map { |u| u.reload.approved }).to all(be(true))
          expect(ActionMailer::Base.deliveries.flat_map(&:to)).to match_array(applicants.map(&:email))
          expect(ActionMailer::Base.deliveries.map(&:subject).uniq)
            .to eq(["Booking approval request accepted"])
        end

        it "get_sub_space_booking returns the full booking JSON" do
          booking = pending_booking
          sign_in_as(role)
          get get_sub_space_booking_sub_space_booking_index_path, params: { id: booking.id }
          expect(response).to have_http_status(:ok)
          expect(response.parsed_body.keys).to match_array(SubSpaceBooking.column_names)
          expect(response.parsed_body["booking_status_id"]).to eq(booking.booking_status_id)
          expect(response.parsed_body["status"]).to eq("pending")
        end

        it "users returns the matching people as a JSON list" do
          other = create(:user, :regular_user, name: "Listed Person", booking_approval: false)
          sign_in_as(role)
          get users_sub_space_booking_index_path, params: { query: "Listed" }
          expect(response).to have_http_status(:ok)
          expect(response.parsed_body).to eq([{ "id" => other.id, "name" => "Listed Person" }])
        end
      end
    end

    it "publish is bounced for staff (admin-only gate)" do
      booking = pending_booking
      sign_in_as(:staff)
      put sub_space_booking_publish_path(sub_space_booking_id: booking.id)
      expect_bounced_to_root("You don't have access to that page.")
      expect(booking.reload.public).to be(false)
    end
  end

  describe "publish", mutant_expression: "SubSpaceBookingController#publish" do
    it "bounces guests (login gate) and leaves the booking private" do
      booking = pending_booking(public: false)
      put sub_space_booking_publish_path(sub_space_booking_id: booking.id)
      expect_bounced_to_login
      expect(booking.reload.public).to be(false)
    end

    it "answers 404 for an unknown booking when an admin publishes" do
      sign_in_as(:admin)
      put sub_space_booking_publish_path(sub_space_booking_id: 99_999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "request_access (user_account gate)", mutant_expression: "SubSpaceBookingController#request_access" do
    it "redirects guests to the login page with the sign-in alert and records nothing" do
      put request_access_sub_space_booking_index_path, params: { comments: "x", identity: "Other" }
      expect(response).to redirect_to(login_path)
      expect(flash[:alert]).to eq("You must be logged in to view this page.")
      expect(UserBookingApproval.count).to eq(0)
    end
  end

  # ------------------------------------------------- owner-or-admin (belongs)

  describe "edit / update / delete (user_booking_belongs: owner or admin only)",
    mutant_expression: [
      "SubSpaceBookingController#edit",
      "SubSpaceBookingController#update",
      "SubSpaceBookingController#delete",
    ] do
    let(:booking) { pending_booking }
    let(:patch_params) do
      { sub_space_booking: { start_time: "2027-04-03 12:00", end_time: "2027-04-03 13:00",
                             name: "Changed", description: "D" } }
    end

    %i[guest staff].each do |role|
      context "as a #{role} who is not the owner" do
        it "edit is bounced with the owner-or-admin alert" do
          sign_in_as(role)
          get sub_space_booking_edit_path(sub_space_booking_id: booking.id)
          expect_bounced(role, owner_alert)
        end

        it "update is bounced and changes nothing" do
          sign_in_as(role)
          patch sub_space_booking_update_path(sub_space_booking_id: booking.id), params: patch_params
          expect_bounced(role, owner_alert)
          expect(booking.reload.name).not_to eq("Changed")
        end

        it "delete is bounced and the booking survives" do
          sign_in_as(role)
          delete sub_space_booking_delete_path(booking.id)
          expect_bounced(role, owner_alert)
          expect(SubSpaceBooking.exists?(booking.id)).to be(true)
        end
      end
    end

    it "lets an admin update a PENDING booking of another user" do
      sign_in_as(:admin)
      patch sub_space_booking_update_path(sub_space_booking_id: booking.id), params: patch_params
      expect(flash[:notice]).to eq("Successfully updated booking")
      expect(booking.reload.name).to eq("Changed")
    end

    it "lets an admin edit and update an APPROVED booking (owners cannot)" do
      approved = pending_booking
      approved.change_status!(@approved_status)
      sign_in_as(:admin)
      get sub_space_booking_edit_path(sub_space_booking_id: approved.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Edit Booking")
      patch sub_space_booking_update_path(sub_space_booking_id: approved.id), params: patch_params
      expect(response).to redirect_to(
        sub_space_booking_index_path(anchor: "booking-calendar-tab", room: subspace.id)
      )
      expect(approved.reload.name).to eq("Changed")
      expect(status_name(approved)).to eq("Approved")
    end

    it "lets the owner edit a DECLINED booking (only PENDING-by-others and APPROVED are blocked)" do
      declined = pending_booking
      declined.change_status!(@declined_status)
      log_in!(owner)
      get sub_space_booking_edit_path(sub_space_booking_id: declined.id)
      expect(response).to have_http_status(:ok)
      patch sub_space_booking_update_path(sub_space_booking_id: declined.id), params: patch_params
      expect(declined.reload.name).to eq("Changed")
      expect(status_name(declined)).to eq("Declined")
    end

    it "lets an admin delete another user's booking and removes both rows" do
      booking = create(:sub_space_booking, :with_old_status_row, sub_space: subspace, user: owner,
                       start_time: DateTime.parse("2027-04-03 10:00"), end_time: DateTime.parse("2027-04-03 11:00"))
      status_id = booking.sub_space_booking_status_id
      expect(status_id).to be_present
      sign_in_as(:admin)
      delete sub_space_booking_delete_path(booking.id)
      expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-tab"))
      expect(SubSpaceBooking.exists?(booking.id)).to be(false)
      expect(SubSpaceBookingStatus.exists?(status_id)).to be(false)
    end
  end

  describe "bookings without an owner",
    mutant_expression: [
      "SubSpaceBookingController#edit",
      "SubSpaceBookingController#update",
      "SubSpaceBookingController#delete",
    ] do
    # the user_account
    # gate now redirects guests to login before `nil == nil` in the owner gate
    # can pass them.
    it "bounces a guest on update and delete of a booking whose user_id is NULL" do
      orphan = pending_booking
      orphan.update_column(:user_id, nil)

      get sub_space_booking_edit_path(sub_space_booking_id: orphan.id)
      expect_bounced_to_login

      patch sub_space_booking_update_path(sub_space_booking_id: orphan.id),
            params: { sub_space_booking: { start_time: "2027-04-03 12:00", end_time: "2027-04-03 13:00",
                                           name: "GuestEdit", description: "D" } }
      expect_bounced_to_login
      expect(orphan.reload.name).not_to eq("GuestEdit")

      delete sub_space_booking_delete_path(orphan.id)
      expect_bounced_to_login
      expect(SubSpaceBooking.exists?(orphan.id)).to be(true)
    end
  end

  describe "delete_remaining_recurring (inline owner/admin check)",
    mutant_expression: "SubSpaceBookingController#delete_remaining_recurring" do
    let(:recurring) { RecurringBooking.create! }
    let!(:first_booking) { pending_booking(recurring_booking: recurring) }
    let!(:second_booking) do
      pending_booking(recurring_booking: recurring,
                      start_time: DateTime.parse("2027-04-10 10:00"),
                      end_time: DateTime.parse("2027-04-10 11:00"))
    end

    %i[guest regular staff].each do |role|
      it "bounces a #{role} who is not the owner and deletes nothing" do
        sign_in_as(role)
        delete delete_remaining_recurring_sub_space_booking_path(first_booking.id)
        expect_bounced(role, "You are not authorized to view this page.")
        expect(SubSpaceBooking.where(id: [first_booking.id, second_booking.id]).count).to eq(2)
      end
    end

    it "lets an admin clear the series" do
      sign_in_as(:admin)
      delete delete_remaining_recurring_sub_space_booking_path(first_booking.id)
      expect(flash[:notice])
        .to eq("Remaining bookings for #{subspace.name} deleted successfully.")
      expect(SubSpaceBooking.where(id: [first_booking.id, second_booking.id])).to be_empty
    end

    it "keeps EARLIER occurrences when deleting from a later booking, and leaves the RecurringBooking row behind" do
      log_in!(owner)
      delete delete_remaining_recurring_sub_space_booking_path(second_booking.id)
      expect(SubSpaceBooking.exists?(first_booking.id)).to be(true)
      expect(SubSpaceBooking.exists?(second_booking.id)).to be(false)
      expect(RecurringBooking.exists?(recurring.id)).to be(true)
    end

    it "answers 404 for an unknown id" do
      sign_in_as(:admin)
      delete delete_remaining_recurring_sub_space_booking_path(99_999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------- bulk_approve_decline

  describe "bulk_approve_decline gate", mutant_expression: "SubSpaceBookingController#bulk_approve_decline" do
    # bulk_approve_decline is behind ensure_staff and the
    # user_account gate now really redirects guests to login.
    it "bounces a guest to login and changes nothing (no status change, no mail)" do
      b1 = pending_booking
      b2 = pending_booking(start_time: DateTime.parse("2027-04-04 10:00"),
                           end_time: DateTime.parse("2027-04-04 11:00"))

      perform_enqueued_jobs do
        %w[approve decline].each do |bulk_status|
          put bulk_approve_decline_sub_space_booking_index_path,
              params: { sub_space_booking_ids: [b1.id, b2.id], bulk_status: bulk_status }
          expect_bounced_to_login
        end
      end

      expect([b1, b2].map { |b| status_name(b) }).to eq(%w[Pending Pending])
      expect(b1.approved_by_id).to be_nil
      expect(b1.approved_at).to be_nil
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "bounces a regular user with the staff alert and changes nothing" do
      booking = pending_booking
      sign_in_as(:regular)
      %w[approve decline].each do |bulk_status|
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [booking.id], bulk_status: bulk_status }
        expect_bounced_to_root(staff_only_alert)
      end
      expect(status_name(booking)).to eq("Pending")
    end

    it "lets staff approve (mailing each owner) and decline" do
      b1 = pending_booking
      b2 = pending_booking(start_time: DateTime.parse("2027-04-04 10:00"),
                           end_time: DateTime.parse("2027-04-04 11:00"))
      b3 = pending_booking(start_time: DateTime.parse("2027-04-05 10:00"),
                           end_time: DateTime.parse("2027-04-05 11:00"))
      sign_in_as(:staff)

      perform_enqueued_jobs do
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [b1.id, b2.id], bulk_status: "approve" }
      end
      expect(response).to redirect_to(sub_space_booking_index_path(anchor: "booking-admin-tab"))
      expect(flash[:notice]).to eq("Bookings approved successfully.")
      expect([b1, b2].map { |b| status_name(b) }).to eq(%w[Approved Approved])
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to eq([b1.user.email, b2.user.email])

      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [b3.id], bulk_status: "decline" }
      expect(flash[:notice]).to eq("Bookings declined successfully.")
      expect(status_name(b3)).to eq("Declined")
      expect(status_name(b1)).to eq("Approved")
    end

    it "declines several bookings at once and mails the booker for each" do
      b1 = pending_booking
      b2 = pending_booking(start_time: DateTime.parse("2027-04-04 10:00"),
                           end_time: DateTime.parse("2027-04-04 11:00"))
      sign_in_as(:staff)

      perform_enqueued_jobs do
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [b1.id, b2.id], bulk_status: "decline" }
      end

      expect([b1, b2].map { |b| status_name(b) }).to eq(%w[Declined Declined])
      expect(SubSpaceBookingStatus.where(sub_space_booking_id: [b1.id, b2.id])).to be_empty
      expect(ActionMailer::Base.deliveries.size).to eq(2)
    end

    it "ignores ids that do not exist and reports them as skipped (staff)" do
      sign_in_as(:staff)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [99_999_999], bulk_status: "approve" }
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to include("1 selected booking(s)")
    end

    it "stamps the signed-in approver on a bulk approval" do
      booking = pending_booking
      staff = sign_in_as(:staff)
      put bulk_approve_decline_sub_space_booking_index_path,
          params: { sub_space_booking_ids: [booking.id], bulk_status: "approve" }
      expect(booking.reload.approved_by_id).to eq(staff.id)
      expect(booking.approved_at).to be_present
    end
  end

  describe "users JSON", mutant_expression: "SubSpaceBookingController#users" do
    it "exposes only id and name, not email, tokens or other columns, to staff" do
      subject_user = create(:user, :regular_user, name: "Needle Person", access_token: "ghp_secret_token_value")
      sign_in_as(:staff)

      get users_sub_space_booking_index_path, params: { query: "Needle" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([{ "id" => subject_user.id, "name" => "Needle Person" }])
    end

    it "lists only the users matching the query" do
      create(:user, :regular_user, name: "Needle Person")
      create(:user, :regular_user, name: "Other Person")
      sign_in_as(:admin)
      get users_sub_space_booking_index_path, params: { query: "Needle" }
      expect(response.parsed_body.pluck("name")).to eq(["Needle Person"])
    end
  end

  describe "CSRF", mutant_expression: "SubSpaceBookingController#create" do
    # Forgery protection runs on every non-GET request (and is on in the test env).
    it "refuses a token-less cross-site POST on an HTML form action, creating nothing" do
      user = create(:user, :regular_user, booking_approval: true)
      log_in!(user)

      expect do
        post sub_space_booking_index_path,
             params: { sub_space_booking: { sub_space_id: subspace.id,
                                            start_time: "2027-03-03 10:00",
                                            end_time: "2027-03-03 11:00",
                                            name: "NoTokenBooking",
                                            description: "no csrf token sent" } },
             headers: { "Origin" => "https://evil.example",
                        "Referer" => "https://evil.example/forged-form.html" },
             without_csrf_token: true
      end.not_to change(SubSpaceBooking, :count)
      expect(flash[:alert]).to eq("Your session changed; please try again.")
    end
  end
end
