# frozen_string_literal: true

require "rails_helper"

# Real second connections, committed data. A space is held before any row under it is: its calendar list is written
# again by one save at a time, and a save of staff spaces waits for a deletion of one of them instead of meeting it
# half way (the deletion holds the space and then removes its staff's rows).
RSpec.describe Space, "rows written under concurrency", type: :model do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(StaffNeededCalendar, StaffSpace, described_class, User) }
  # An earlier space, so that holding any one space is not holding this one.
  let!(:other_space) { create(:space) }
  let!(:space) { create(:space) }

  after { delete_created_since_mark(StaffNeededCalendar, StaffSpace, User, described_class) }

  describe "its calendar list saved twice at once", mutant_expression: "StaffNeededCalendar.replace_for_space!" do
    def save_list(link)
      StaffNeededCalendar.replace_for_space!(space.id, [{ calendar_url: link, role: "open_hours" }])
    end

    def stored = StaffNeededCalendar.where(space_id: space.id).pluck(:calendar_url)

    it "keeps the later list alone when the space had none" do
      while_another_writes(-> { save_list("https://x.test/first.ics") }) { save_list("https://x.test/second.ics") }

      expect(stored).to eq(["https://x.test/second.ics"])
    end

    it "keeps the later list alone when the space had one" do
      StaffNeededCalendar.create!(space: space, calendar_url: "https://x.test/old.ics")
      first = -> { StaffNeededCalendar.replace_for_space!(space.id, [{ calendar_url: "https://x.test/first.ics" }]) }

      while_another_writes(first) { save_list("https://x.test/second.ics") }

      expect(stored).to eq(["https://x.test/second.ics"])
    end

    it "does not wait for another space" do
      while_another_holds(other_space) { save_list("https://x.test/first.ics") }

      expect(stored).to eq(["https://x.test/first.ics"])
    end

    it "does not wait for a row that only refers to the space" do
      while_another_refers_to(space) { save_list("https://x.test/first.ics") }

      expect(stored).to eq(["https://x.test/first.ics"])
    end
  end

  describe "deleted while staff are moved into and out of it",
           mutant_expression: ["User#assign_spaces!", "User#add_spaces!", "User#recording_space_changes",
                               "User#hold_spaces"] do
    let!(:admin) { create(:user, :admin) }
    # Saved in id order: the one taken out of the space first, then the one put in.
    let!(:leaving) { create(:user, :staff) }
    let!(:joining) { create(:user, :staff) }

    before { StaffSpace.create!(user: leaving, space: space) }

    def move_staff = User.assign_spaces_to!({ leaving.id => [], joining.id => [space.id] }, by: admin)

    # The deletion parks once it holds the space, until resumed.
    def park_deletion(paused, resume)
      allow_any_instance_of(described_class).to receive(:blocking_records).and_wrap_original do |original|
        original.call.tap do
          paused << database_session
          ThreadPause.park(resume)
        end
      end
    end

    # The thread that deletes the space, parked with the space held, and the id of its database session.
    def hold_deletion(resume)
      paused = Queue.new
      park_deletion(paused, resume)
      deleting = in_thread { described_class.find(space.id).destroy! }
      [deleting, ThreadPause.await(paused, "the deletion")]
    end

    def race_against_deletion(&change)
      resume = Queue.new
      deleting, session = hold_deletion(resume)
      changing = in_thread(&change)
      met = release_once_waited_for(session, resume, Queue.new)
      results = [deleting.value, changing.value]
      expect(met).to be(true)
      results
    end

    it "deletes the space, and refuses the move for the one put into it" do
      deletion, move = race_against_deletion { move_staff }

      expect(deletion).to be_a(described_class).and be_destroyed
      expect(move).to be_a(User::SpacesNotAssignedError).and have_attributes(user: joining)
      expect(StaffSpace.where(user_id: [leaving.id, joining.id])).to be_empty
      expect(AdminChange.where(subject_id: [leaving.id, joining.id])).to be_empty
    end

    %i[add_spaces! assign_spaces!].each do |change|
      it "is refused by #{change} to someone who is given it" do
        deletion, refusal = race_against_deletion { User.find(joining.id).public_send(change, [space.id], by: admin) }

        expect(deletion).to be_destroyed
        expect(refusal).to be_a(User::SpacesNotAssignedError)
      end
    end

    it "does not wait for a space it does not touch" do
      while_another_holds(other_space) { move_staff }

      expect(StaffSpace.where(space_id: space.id).pluck(:user_id)).to eq([joining.id])
    end

    it "does not wait for a row that only refers to the space" do
      while_another_refers_to(space) { move_staff }

      expect(StaffSpace.where(space_id: space.id).pluck(:user_id)).to eq([joining.id])
      recorded = AdminChange.where(subject_id: [leaving.id, joining.id]).order(:subject_id).map do |change|
        [change.subject_id, change.actor_id, change.details["added"].pluck("id"), change.details["removed"].pluck("id")]
      end
      expect(recorded).to eq([[leaving.id, admin.id, [], [space.id]], [joining.id, admin.id, [space.id], []]])
    end
  end
end
