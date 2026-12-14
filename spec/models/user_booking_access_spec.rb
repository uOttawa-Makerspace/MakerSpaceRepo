# frozen_string_literal: true

require "rails_helper"

# How a user's booking access requests are recorded, granted and answered no.

RSpec.describe User, "#request_booking_access", :booking_clock, type: :model do
  let(:user) { create(:user, :regular_user, booking_approval: false) }

  it "saves a pending request dated today with the comments and identity given" do
    request = user.request_booking_access(comments: "For my capstone", identity: "GNG")

    expect(request).to be_persisted
    expect(request.reload).to have_attributes(status: "pending", comments: "For my capstone",
                                              identity: "GNG", date: Time.current.to_date, user_id: user.id)
  end

  it "refuses a user who already has access, saving nothing and saying why" do
    user.update!(booking_approval: true)

    request = user.request_booking_access(comments: "again", identity: "GNG")

    expect(request).not_to be_persisted
    expect(request.errors.details[:base]).to eq([{ error: :already_has_access }])
    expect(user.user_booking_approvals.count).to eq(0)
  end

  it "refuses a user whose request is still pending, saving nothing and saying why" do
    first = user.request_booking_access(comments: "first", identity: "GNG")

    request = user.request_booking_access(comments: "second", identity: "Other")

    expect(request).not_to be_persisted
    expect(request.errors.details[:base]).to eq([{ error: :already_requested }])
    expect(user.user_booking_approvals.pluck(:id)).to eq([first.id])
  end
end

RSpec.describe User, "#approve_booking_access", :booking_clock, type: :model do
  let(:admin) { create(:user, :admin) }
  let(:user) { create(:user, :regular_user, booking_approval: false) }

  def pending_request(created_at)
    UserBookingApproval.create!(user: user, identity: "Other", comments: "c", date: created_at.to_date,
                                created_at: created_at)
  end

  it "approves the request named, not the newest pending one, and records who approved it" do
    older = pending_request(1.day.ago)
    newer = pending_request(1.hour.ago)

    expect(user.approve_booking_access(by: admin, request_id: older.id)).to eq(older.id)

    expect(older.reload).to have_attributes(status: "approved", staff_id: admin.id, decided_by_id: admin.id)
    expect(newer.reload.status).to eq("pending")
    expect(user.reload.booking_approval).to be(true)
  end
end

RSpec.describe User, "#deny_booking_access", :booking_clock, type: :model do
  let(:admin) { create(:user, :admin) }
  let(:user) { create(:user, :regular_user, booking_approval: true) }

  def access_request(status)
    UserBookingApproval.create!(user: user, identity: "Other", comments: "c", date: Date.new(2027, 1, 1),
                                status: status, staff: (admin if status == "approved"))
  end

  it "declines a pending request with the reason and leaves the access the user holds alone" do
    held = access_request("approved")
    pending = access_request("pending")

    expect(user.deny_booking_access(pending, by: admin, reason: "Not needed")).to eq(pending)

    expect(pending.reload).to have_attributes(status: "declined", decided_by_id: admin.id, reason: "Not needed")
    expect(held.reload.status).to eq("approved")
    expect(user.reload.booking_approval).to be(true)
  end

  it "revokes an approved request together with every other approved one, and clears the access" do
    one = access_request("approved")
    other = access_request("approved")

    expect(user.deny_booking_access(one, by: admin, reason: "Left the team")).to eq(one)

    [one, other].each do |row|
      expect(row.reload).to have_attributes(status: "revoked", decided_by_id: admin.id, reason: "Left the team")
    end
    expect(user.reload.booking_approval).to be(false)
  end

  it "answers the request as it is stored now, not as the caller last read it" do
    user.update!(booking_approval: false)
    stale = access_request("pending")
    user.approve_booking_access(by: admin, request_id: stale.id)

    user.deny_booking_access(stale, by: admin, reason: "r")

    expect(UserBookingApproval.find(stale.id).status).to eq("revoked")
    expect(user.reload.booking_approval).to be(false)
  end
end

RSpec.describe User, "#booking_access_grantable_by?", :booking_clock, type: :model do
  let(:member) { create(:user, :regular_user) }

  it "is refused for the account itself" do
    expect(member.booking_access_grantable_by?(member)).to be(false)
  end

  it "is refused for an admin on their own account" do
    admin = create(:user, :admin)
    expect(admin.booking_access_grantable_by?(admin)).to be(false)
  end

  it "is refused for a staff member on their own account" do
    staff = create(:user, :staff)
    expect(staff.booking_access_grantable_by?(staff)).to be(false)
  end

  it "is allowed for other staff" do
    expect(member.booking_access_grantable_by?(create(:user, :staff))).to be(true)
  end

  it "is allowed for an admin on another account" do
    expect(member.booking_access_grantable_by?(create(:user, :admin))).to be(true)
  end

  it "is refused for a guest" do
    expect(member.booking_access_grantable_by?(User.new)).to be(false)
  end
end
