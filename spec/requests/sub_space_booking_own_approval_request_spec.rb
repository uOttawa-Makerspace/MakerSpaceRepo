# frozen_string_literal: true

require "rails_helper"

# Someone else must approve a booking or grant booking access: staff and admins are refused on their own
# booking and their own account. Declining or denying one's own item stays allowed (withdrawing it).
RSpec.describe "Own bookings and booking access",
  :booking_clock,
  type: :request,
  mutant_expression: "SubSpaceBookingController*" do
  before do
    @pending_status = create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
    @declined_status = create(:booking_status, :rejected)
    ActionMailer::Base.deliveries.clear
  end

  let(:subspace) { create(:sub_space, space: create(:space)) }
  let(:admin_tab) { sub_space_booking_index_path(anchor: "booking-admin-tab") }

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def pending_booking(user, day: 3)
    booking = create(:sub_space_booking,
                     sub_space: subspace, user: user,
                     start_time: DateTime.parse("2027-04-0#{day} 10:00"),
                     end_time: DateTime.parse("2027-04-0#{day} 11:00"))
    booking.change_status!(@pending_status)
    booking
  end

  def pending_request(user)
    UserBookingApproval.create!(user: user, identity: "Other", status: "pending", comments: "please",
                                date: Date.new(2027, 1, 1))
  end

  def status_name(booking)
    booking.reload.booking_status.name
  end

  { staff: "staff member", admin: "admin" }.each do |role, label|
    describe "a #{label} acting on their own items" do
      let(:actor) { create(:user, role, booking_approval: true) }
      let(:other) { create(:user, :regular_user, booking_approval: true) }

      before { log_in!(actor) }

      it "cannot approve their own booking" do
        booking = pending_booking(actor)
        perform_enqueued_jobs { put sub_space_booking_approve_path(sub_space_booking_id: booking.id) }
        expect(response).to redirect_to(admin_tab)
        expect(flash[:alert]).to eq("You cannot approve your own booking; someone else must approve it.")
        expect(status_name(booking)).to eq("Pending")
        expect(booking.approved_by_id).to be_nil
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "may decline their own booking" do
        booking = pending_booking(actor)
        put sub_space_booking_decline_path(sub_space_booking_id: booking.id)
        expect(status_name(booking)).to eq(@declined_status.name)
      end

      it "cannot grant booking access to their own account by id" do
        actor.update!(booking_approval: false)
        expect { put approve_access_sub_space_booking_index_path, params: { user_id: actor.id } }
          .not_to change(UserBookingApproval, :count)
        expect(flash[:alert]).to include("You cannot grant booking access to your own account")
        expect(actor.reload.booking_approval).to be(false)
      end

      it "cannot approve their own access request" do
        actor.update!(booking_approval: false)
        row = pending_request(actor)
        put approve_access_sub_space_booking_index_path, params: { id: row.id }
        expect(flash[:alert]).to include("You cannot grant booking access to your own account")
        expect(row.reload.status).to eq("pending")
        expect(actor.reload.booking_approval).to be(false)
      end

      it "may deny their own access request" do
        row = pending_request(actor)
        put deny_access_sub_space_booking_index_path, params: { id: row.id }
        expect(row.reload.status).to eq("declined")
      end

      it "skips their own bookings in a bulk approve, approves the rest and reports both" do
        mine = pending_booking(actor)
        theirs = pending_booking(other, day: 4)
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [mine.id, theirs.id], bulk_status: "approve" }
        expect(status_name(mine)).to eq("Pending")
        expect(status_name(theirs)).to eq(@approved_status.name)
        expect(flash[:notice]).to eq("Bookings approved successfully.")
        expect(flash[:alert]).to eq(
          "1 selected booking(s) were your own and were skipped; someone else must approve them."
        )
      end

      it "changes nothing and says so when every selected booking is their own" do
        mine = [pending_booking(actor), pending_booking(actor, day: 4)]
        perform_enqueued_jobs do
          put bulk_approve_decline_sub_space_booking_index_path,
              params: { sub_space_booking_ids: mine.map(&:id), bulk_status: "approve" }
        end
        expect(mine.map { |booking| status_name(booking) }).to eq(%w[Pending Pending])
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq(
          "2 selected booking(s) were your own and were skipped; someone else must approve them."
        )
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "changes nothing and says so when every selected access request is their own" do
        actor.update!(booking_approval: false)
        mine = pending_request(actor)
        perform_enqueued_jobs do
          put bulk_approve_access_sub_space_booking_index_path, params: { user_booking_approval_ids: [mine.id] }
        end
        expect(mine.reload.status).to eq("pending")
        expect(actor.reload.booking_approval).to be(false)
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq(
          "1 selected request(s) were your own and were skipped; someone else must approve them."
        )
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "does not call an own, already approved request own, and never grants it again" do
        row = pending_request(actor)
        row.update_columns(status: "approved")
        actor.update!(booking_approval: false)
        put bulk_approve_access_sub_space_booking_index_path, params: { user_booking_approval_ids: [row.id] }
        expect(flash[:alert]).to eq("1 selected request(s) were already approved and were skipped.")
        expect(actor.reload.booking_approval).to be(false)
      end

      it "may decline their own booking in a bulk decline" do
        mine = pending_booking(actor)
        put bulk_approve_decline_sub_space_booking_index_path,
            params: { sub_space_booking_ids: [mine.id], bulk_status: "decline" }
        expect(status_name(mine)).to eq(@declined_status.name)
        expect(flash[:alert]).to be_nil
      end

      it "skips their own access request in a bulk approve, approves the rest and reports both" do
        actor.update!(booking_approval: false)
        mine = pending_request(actor)
        theirs = pending_request(create(:user, :regular_user, booking_approval: false))
        put bulk_approve_access_sub_space_booking_index_path,
            params: { user_booking_approval_ids: [mine.id, theirs.id] }
        expect(mine.reload.status).to eq("pending")
        expect(theirs.reload.status).to eq("approved")
        expect(actor.reload.booking_approval).to be(false)
        expect(flash[:alert]).to eq(
          "1 selected request(s) were your own and were skipped; someone else must approve them."
        )
      end
    end

    describe "another #{label} acting on someone else's items" do
      let(:actor) { create(:user, role, booking_approval: true) }
      let(:member) { create(:user, :regular_user, booking_approval: false) }

      before { log_in!(actor) }

      it "approves the booking" do
        booking = pending_booking(member)
        put sub_space_booking_approve_path(sub_space_booking_id: booking.id)
        expect(status_name(booking)).to eq(@approved_status.name)
        expect(booking.approved_by_id).to eq(actor.id)
      end

      it "grants the access request" do
        row = pending_request(member)
        put approve_access_sub_space_booking_index_path, params: { id: row.id }
        expect(row.reload.status).to eq("approved")
        expect(member.reload.booking_approval).to be(true)
      end
    end
  end
end
