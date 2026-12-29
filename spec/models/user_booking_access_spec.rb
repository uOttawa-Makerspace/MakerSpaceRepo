# frozen_string_literal: true

require "rails_helper"

# How a user's booking access requests are recorded, granted and answered no, and which one speaks for the user.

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

# Which booking access request speaks for a user, and when an access counts as already on record.
RSpec.describe User, "#booking_access_request", :booking_clock, type: :model,
                                                                mutant_expression: ["User#booking_access_request",
                                                                                    "User#approved_booking_request",
                                                                                    "User#describes_booking_access?"] do
  let(:admin) { create(:user, :admin) }
  let(:user) { create(:user, :regular_user, booking_approval: true) }

  def access_request(status, sent: 1.day.ago)
    UserBookingApproval.create!(user: user, identity: "Other", comments: "c", date: sent.to_date, created_at: sent,
                                status: status, staff: (admin if status == "approved"))
  end

  def answers
    [user.booking_access_request, user.approved_booking_request]
  end

  def without_access
    user.update!(booking_approval: false)
  end

  it "is nothing for a user who never asked, with or without access" do
    expect(answers).to eq([nil, nil])
    without_access
    expect(answers).to eq([nil, nil])
  end

  it "is the newest request, by when it was sent, when none is pending" do
    newer = access_request("revoked", sent: 1.day.ago)
    access_request("approved", sent: 3.days.ago)

    expect(answers).to eq([newer, nil])
  end

  it "is the pending request even when a newer one was answered" do
    pending = access_request("pending", sent: 3.days.ago)
    access_request("approved", sent: 1.day.ago)

    expect(answers).to eq([pending, nil])
  end

  it "is the approved request, also as the approval behind the access, while the access is held" do
    approved = access_request("approved")

    expect(answers).to eq([approved, approved])
  end

  it "is nothing once the access behind an approved request was cleared" do
    access_request("approved")
    without_access

    expect(answers).to eq([nil, nil])
  end

  it "still reports a pending, declined or revoked request to a user without access" do
    without_access

    %w[pending declined revoked].each do |status|
      request = access_request(status)
      expect(answers).to eq([request, nil]), status
      request.destroy!
    end
  end
end

# What approving does when the user already holds the access: the answer is nil when the grant is on record.
RSpec.describe User, "#approve_booking_access and a grant already on record", :booking_clock,
               type: :model, mutant_expression: ["User#approve_booking_access",
                                                "User#booking_access_on_record?"] do
  let(:admin) { create(:user, :admin) }
  let(:user) { create(:user, :regular_user, booking_approval: true) }

  def access_request(status)
    UserBookingApproval.create!(user: user, identity: "Other", comments: "c", date: Date.current,
                                status: status, staff: (admin if status == "approved"))
  end

  def approve(request = nil)
    user.approve_booking_access(by: admin, request_id: request&.id)
  end

  def statuses
    user.user_booking_approvals.pluck(:status).sort
  end

  it "changes nothing for an approved request while the user has the access" do
    approved = access_request("approved")

    expect { expect(approve(approved)).to be_nil }.not_to(change { [statuses, user.admin_changes.count] })
  end

  it "refuses an approved request once the access was cleared, leaving it cleared" do
    approved = access_request("approved")
    user.update!(booking_approval: false)

    expect { approve(approved) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(user.reload.booking_approval).to be(false)
  end

  it "adds no request for a user whose access already has an approved one" do
    access_request("approved")

    expect(approve).to be_nil
    expect(statuses).to eq(["approved"])
  end

  it "records a request for a user with the access but no approved one" do
    access_request("declined")

    expect(approve).to be_present
    expect(statuses).to eq(%w[approved declined])
  end

  it "grants anew to a user whose access was cleared, although an earlier request was approved" do
    access_request("approved")
    user.update!(booking_approval: false)

    expect(approve).to be_present
    expect(statuses).to eq(%w[approved approved])
    expect(user.reload.booking_approval).to be(true)
  end

  it "answers a request still waiting, even when another was approved" do
    access_request("approved")
    pending = access_request("pending")

    expect(approve(pending)).to eq(pending.id)
    expect(pending.reload.status).to eq("approved")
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

  def history
    AdminChange.where(subject_id: user.id).order(:id).map { |row| [row.action, row.actor_id, row.details] }
  end

  it "records a decline and a revoke in the member's change history, each once" do
    pending = access_request("pending")
    held = access_request("approved")

    2.times { user.deny_booking_access(pending, by: admin) }
    user.deny_booking_access(held, by: admin, reason: "Left the team")

    expect(history).to eq([["booking_access_declined", admin.id, { "request_id" => pending.id }],
                           ["booking_access_revoked", admin.id, { "request_id" => held.id }]])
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
