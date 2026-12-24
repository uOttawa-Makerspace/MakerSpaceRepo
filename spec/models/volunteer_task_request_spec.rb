# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerTaskRequest, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
      it { should belong_to(:volunteer_task).without_validating_presence }
    end
  end

  describe "#scopes" do
    before(:each) do
      create(:volunteer_task_request, :approved)
      create(:volunteer_task_request, :approved)
      create(:volunteer_task_request, :rejected)
      create(:volunteer_task_request, :rejected)
      create(:volunteer_task_request, :rejected)
      create(:volunteer_task_request, :not_processed)
    end

    context "approved" do
      it "should get the approved hours" do
        expect(VolunteerTaskRequest.approved.count).to eq(2)
      end
    end

    context "rejected" do
      it "should get the rejected hours" do
        expect(VolunteerTaskRequest.rejected.count).to eq(3)
      end
    end

    context "not_processed" do
      it "should get the not_processed hours" do
        expect(VolunteerTaskRequest.not_processed.count).to eq(1)
      end
    end

    context "processed" do
      it "should get the processed hours" do
        expect(VolunteerTaskRequest.processed.count).to eq(5)
      end
    end
  end

  describe "#hours" do
    let(:task) { create(:volunteer_task, hours: 3) }
    let(:request) { create(:volunteer_task_request, :approved, volunteer_task: task) }

    def store_hours(total_time, **attributes)
      create(:volunteer_hour, user: request.user, volunteer_task: task, date_of_task: request.created_at,
        total_time: total_time, approval: true, **attributes)
    end

    it "is what is stored for the member since the request was paid, 0 included" do
      stored = store_hours(2)
      expect(request.reload.hours).to eq(2)
      stored.update!(total_time: 0)
      expect(request.reload.hours).to eq(0)
      expect(described_class.includes(:award).find(request.id).hours).to eq(0)
    end

    it "is found for the row the approval itself writes" do
      request.pay_award
      task.update!(hours: 5)
      expect(request.reload.award).to eq(VolunteerHour.sole)
      expect(request.hours).to eq(3)
    end

    it "is 0 for a request nothing was paid for" do
      store_hours(1, user: create(:user, :volunteer))
      store_hours(1, volunteer_task: create(:volunteer_task))
      store_hours(1, date_of_task: request.created_at - 1.day)
      store_hours(1, approval: false)
      expect(request.reload.hours).to eq(0)
    end

    it "is 0 for a request whose task is gone" do
      request.update_columns(volunteer_task_id: nil)
      expect(request.reload.hours).to eq(0)
    end
  end

  describe "model methods" do
    context "#status" do
      it "should be approved" do
        create(:volunteer_task_request, :approved)
        expect(VolunteerTaskRequest.last.status).to eq("Approved")
      end

      it "should be not approved" do
        create(:volunteer_task_request, :rejected)
        expect(VolunteerTaskRequest.last.status).to eq("Not Approved")
      end

      it "should be not accessed" do
        create(:volunteer_task_request, :not_processed)
        expect(VolunteerTaskRequest.last.status).to eq("Not accessed")
      end
    end

    context "#volunteer_task_join" do
      it "should create volunteer hour" do
        task_request = create(:volunteer_task_request)
        create(
          :volunteer_task_join,
          :active,
          volunteer_task_id: task_request.volunteer_task.id,
          user_id: task_request.user_id
        )
        expect(task_request.reload.volunteer_task_join.user_id).to eq(task_request.user_id)
        expect(task_request.volunteer_task_join.volunteer_task_id).to eq(task_request.volunteer_task_id)
      end
    end
  end

  describe ".file_for" do
    let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
    let(:task) { create(:volunteer_task) }

    def filed = VolunteerTaskRequest.where(user_id: volunteer.id, volunteer_task_id: task.id)

    it "stores a new open request and returns it" do
      request = VolunteerTaskRequest.file_for(volunteer, task)
      expect(request).to be_persisted
      expect(filed.pluck(:id, :approval)).to eq([[request.id, nil]])
    end

    { "an open" => nil, "an approved" => true }.each do |kind, approval|
      it "returns nothing and stores nothing when there is #{kind} request" do
        create(:volunteer_task_request, user: volunteer, volunteer_task: task, approval: approval)
        expect(VolunteerTaskRequest.file_for(volunteer, task)).to be_nil
        expect(filed.count).to eq(1)
      end
    end

    it "takes a new request after a rejected one" do
      create(:volunteer_task_request, :rejected, user: volunteer, volunteer_task: task)
      expect(VolunteerTaskRequest.file_for(volunteer, task)).to be_persisted
      expect(filed.count).to eq(2)
    end

    it "is not stopped by a request of another member or for another task" do
      create(:volunteer_task_request, :not_processed, user: create(:user), volunteer_task: task)
      create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: create(:volunteer_task))
      expect(VolunteerTaskRequest.file_for(volunteer, task)).to be_persisted
    end
  end
end

# Chunk 13 characterization.
RSpec.describe VolunteerTaskRequest, "status, join lookup and search", type: :model do
  it "#status maps approval to labels" do
    expect(build(:volunteer_task_request, :approved).status).to eq("Approved")
    expect(build(:volunteer_task_request, :rejected).status).to eq("Not Approved")
    expect(build(:volunteer_task_request, :not_processed).status).to eq("Not accessed")
  end

  it "allows duplicates for the same user and task" do
    req = create(:volunteer_task_request, :not_processed)
    expect { create(:volunteer_task_request, user: req.user, volunteer_task: req.volunteer_task) }
      .to change(VolunteerTaskRequest, :count).by(1)
  end

  describe "#volunteer_task_join" do
    let(:req) { create(:volunteer_task_request) }

    it "returns the joined join of the requester on the task, not an ended one" do
      newest = create(:volunteer_task_join, :active, volunteer_task: req.volunteer_task, user: req.user)
      create(:volunteer_task_join, :completed, volunteer_task: req.volunteer_task, user: req.user)
      expect(req.volunteer_task_join).to eq(newest)
    end

    it "is nil without a joined join, or without a task" do
      expect(req.volunteer_task_join).to be_nil
      expect(VolunteerTaskRequest.new.volunteer_task_join).to be_nil
    end
  end

  describe ".filter_by_attribute" do
    let!(:space) { create(:space, name: "Lab Alpha") }
    let!(:user) { create(:user, :volunteer_with_volunteer_program, name: "Ada Lovelace", username: "adal") }
    let!(:task) { create(:volunteer_task, title: "Laser Night", space: space) }
    let!(:hit) { create(:volunteer_task_request, user: user, volunteer_task: task) }
    # Every searched field of the miss is fixed: random factory names (e.g. a username
    # containing "adal", or a space name containing "alpha") made it match the terms below.
    let!(:miss) do
      other_user = create(:user, :volunteer_with_volunteer_program, name: "Grace Hopper", username: "ghopper")
      other_task = create(:volunteer_task, title: "Wood Shop", space: create(:space, name: "Room Beta"))
      create(:volunteer_task_request, user: other_user, volunteer_task: other_task)
    end

    it "returns everything for blank input" do
      expect(described_class.filter_by_attribute(nil)).to include(hit, miss)
      expect(described_class.filter_by_attribute("   ")).to include(hit, miss)
    end

    it "matches user name, username, task title and space name case-insensitively" do
      %w[LOVELACE adal laser ALPHA].each do |term|
        expect(described_class.filter_by_attribute(term)).to eq([hit])
      end
    end

    it "searches the text exactly as typed: no search_ prefix is stripped and + stays a plus" do
      task.update!(title: "C++ Night")
      expect(described_class.filter_by_attribute("c++")).to eq([hit])
      expect(described_class.filter_by_attribute("search_pending=ada")).to be_empty
      expect(described_class.filter_by_attribute("ada+lovelace")).to be_empty
      expect(described_class.filter_by_attribute("ada lovelace")).to eq([hit])
    end

    it "ignores accents and matches wildcard characters literally" do
      user.update!(name: "Adà Lovelace")
      task.update!(title: "100% Laser_Night")
      expect(described_class.filter_by_attribute("ada love")).to eq([hit])
      expect(described_class.filter_by_attribute("%")).to eq([hit])
      expect(described_class.filter_by_attribute("laser_n")).to eq([hit])
      expect(described_class.filter_by_attribute("laser_x")).to be_empty
      expect(described_class.filter_by_attribute("_")).to eq([hit])
      expect(described_class.filter_by_attribute("w_o")).to be_empty
    end
  end

  describe "#award_paid? and #pay_award" do
    let(:request) { create(:volunteer_task_request, :not_processed, user: create(:user, :volunteer_with_volunteer_program), volunteer_task: create(:volunteer_task, cc: 7, hours: 2)) }

    it "pays once and reports the award as paid afterwards" do
      expect(request).not_to be_award_paid
      request.pay_award
      expect(request).to be_award_paid
      expect { request.pay_award }.not_to change { [CcMoney.count, VolunteerHour.count] }
      expect(CcMoney.where(user_id: request.user_id).pluck(:cc)).to eq([7])
    end

    # The hours row cannot fail on real data today, so the second write is stubbed at the class method that makes it.
    it "pays neither the CC money nor the hours when the hours row is refused, so a rerun can pay both" do
      allow(VolunteerHour).to receive(:create_volunteer_hour_from_approval).and_return(VolunteerHour.new)
      expect { request.pay_award }.to raise_error(ActiveRecord::RecordInvalid)
      expect(CcMoney.where(user_id: request.user_id)).to be_empty
      expect(request).not_to be_award_paid

      allow(VolunteerHour).to receive(:create_volunteer_hour_from_approval).and_call_original
      expect { request.pay_award }.to change { [CcMoney.count, VolunteerHour.count] }.by([1, 1])
    end

    it "pays nothing and writes no hours when the CC money row is refused as invalid" do
      allow(CcMoney).to receive(:create_cc_money_from_approval).and_return(CcMoney.new)
      expect { request.pay_award }.to raise_error(ActiveRecord::RecordInvalid)
      expect(VolunteerHour.where(user_id: request.user_id)).to be_empty
    end

    it "counts an award the unique index refuses as already paid and writes no hours" do
      CcMoney.create_cc_money_from_approval(request.volunteer_task_id, request.user_id, 7)
      allow(request).to receive(:award_paid?).and_return(false)
      expect { request.pay_award }.not_to(change { [CcMoney.count, VolunteerHour.count] })
    end
  end

  describe "#approvable_by?" do
    let(:subject_user) { create(:user, :regular_user) }
    let(:record) { create(:volunteer_task_request, :not_processed, user: subject_user) }

    it "is refused for the person it belongs to" do
      expect(record.approvable_by?(subject_user)).to be(false)
    end

    it "is refused for an admin it belongs to" do
      admin = create(:user, :admin)
      expect(create(:volunteer_task_request, :not_processed, user: admin).approvable_by?(admin)).to be(false)
    end

    it "is allowed for other staff" do
      expect(record.approvable_by?(create(:user, :staff))).to be(true)
    end

    it "is allowed for another admin" do
      expect(record.approvable_by?(create(:user, :admin))).to be(true)
    end

    it "is refused for a guest" do
      expect(record.approvable_by?(User.new)).to be(false)
    end
  end
end
