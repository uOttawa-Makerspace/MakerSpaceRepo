# frozen_string_literal: true

require "rails_helper"

# "Update this event" in the two calendar dialogs. The dialog posts the start of the occurrence it was opened on
# (`start_date`, as the delete forms do), so that occurrence is the one replaced, whatever date and time the form holds.
RSpec.describe "Changing one occurrence of a series",
  type: :request,
  mutant_expression: [
    "Admin::EventsController*",
    "Admin::EventsController#update_this_occurrence",
    "Admin::EventsController#split_off",
    "Staff::UnavailabilitiesController*",
    "Staff::UnavailabilitiesController#update_this_occurrence",
    "Staff::UnavailabilitiesController#split_opened_occurrence",
    "CalendarDialog*",
    "Reschedulable*",
  ] do
  def at(*parts) = Time.zone.local(*parts)

  def instant(time) = time.utc.iso8601

  # The starts of the series' occurrences in March 2027 (or from `from` to `to`), as it is stored now.
  def occurrences(from = at(2027, 3, 1), to = at(2027, 4, 1))
    stored = series.class.find(series.id)
    RecurringSeries.for_record(stored).occurrences_in(CalendarWindow.new(from, to)).map(&:starts_at)
  end

  def one_offs = series.class.where.not(id: series.id).order(:id).to_a

  def times(record) = [record.start_time, record.end_time]

  # Saves the dialog opened on the occurrence at `opened` with the fields `from` to `to`; no `start_date` when nil.
  def save_this(opened, from, to, keep: false, locale: nil)
    opened = instant(opened) if opened.respond_to?(:utc)
    posted = { update_scope: "this", start_date: opened, keep_series_times: ("1" if keep), locale: locale }.compact
    times = { utc_start_time: instant(from), utc_end_time: instant(to) }
    patch path, params: posted.merge(fields_key => fields.merge(times))
  end

  def snapshot = [series.class.find(series.id).recurrence_rule, one_offs.map(&:id)]

  shared_examples "one occurrence changed from the dialog" do
    let(:first) { at(2027, 3, 1, 10) }
    let(:last) { first + 1.hour }
    let(:rule) { "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO" }

    it "moves the opened Monday to the Tuesday and leaves the other Mondays" do
      save_this(at(2027, 3, 8, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11))

      expect(flash[:notice]).to eq(saved_notice)
      expect(occurrences).to eq([first, at(2027, 3, 15, 10), at(2027, 3, 22, 10), at(2027, 3, 29, 10)])
      expect(one_offs.map { |record| times(record) }).to eq([[at(2027, 3, 9, 10), at(2027, 3, 9, 11)]])
      expect(one_offs.map(&:title)).to eq(["Moved"])
    end

    context "with a daily series" do
      let(:rule) { "DTSTART:20270301T150000Z\nRRULE:FREQ=DAILY;COUNT=4" }

      it "keeps the target date's own occurrence beside the moved one" do
        save_this(at(2027, 3, 2, 10), at(2027, 3, 3, 10), at(2027, 3, 3, 11))

        expect(occurrences).to eq([first, at(2027, 3, 3, 10), at(2027, 3, 4, 10)])
        expect(one_offs.map(&:start_time)).to eq([at(2027, 3, 3, 10)])
      end
    end

    it "changes the opened occurrence to another time of its date" do
      save_this(at(2027, 3, 8, 10), at(2027, 3, 8, 14), at(2027, 3, 8, 16))

      expect(occurrences).to eq([first, at(2027, 3, 15, 10), at(2027, 3, 22, 10), at(2027, 3, 29, 10)])
      expect(one_offs.map { |record| times(record) }).to eq([[at(2027, 3, 8, 14), at(2027, 3, 8, 16)]])
    end

    context "with an all-day series" do
      let(:first) { at(2027, 3, 1) }
      let(:last) { at(2027, 3, 2) }
      let(:rule) { "DTSTART:20270301T050000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3" }

      it "moves the opened day to another date" do
        save_this(at(2027, 3, 8), at(2027, 3, 11), at(2027, 3, 12))

        expect(occurrences).to eq([first, at(2027, 3, 15)])
        expect(one_offs.map { |record| times(record) }).to eq([[at(2027, 3, 11), at(2027, 3, 12)]])
      end
    end

    it "moves an occurrence from before a clock change to after it" do
      save_this(at(2027, 3, 8, 10), at(2027, 3, 16, 10), at(2027, 3, 16, 11))

      expect(occurrences).to eq([first, at(2027, 3, 15, 10), at(2027, 3, 22, 10), at(2027, 3, 29, 10)])
      expect(one_offs.map { |record| instant(record.start_time) }).to eq(["2027-03-16T14:00:00Z"])
    end

    context "with a series that starts at the second 01:30 of the night the clocks go back" do
      let(:first) { Time.utc(2027, 11, 7, 6, 30).in_time_zone }
      let(:rule) { "DTSTART:20271107T063000Z\nRRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=2" }

      # A page that drew the series from its rule names that occurrence by the first 01:30, the feed by the second.
      ["2027-11-07T06:30:00Z", "2027-11-07T05:30:00Z"].each do |posted|
        it "replaces that occurrence with its real hour when the dialog names it #{posted}" do
          save_this(posted, at(2027, 11, 7, 1, 30), at(2027, 11, 7, 2, 30), keep: true)

          expect(occurrences(at(2027, 11, 1), at(2027, 12, 1))).to eq([at(2027, 11, 14, 1, 30)])
          expect(one_offs.map { |record| times(record) }).to eq([[first, first + 1.hour]])
        end
      end
    end

    # A page opened before the dialog posted the occurrence: removed with the next release.
    describe "from a page that posts no occurrence" do
      it "excludes the posted date at the series' clock time" do
        save_this(nil, at(2027, 3, 8, 14), at(2027, 3, 8, 15))

        expect(occurrences).to eq([first, at(2027, 3, 15, 10), at(2027, 3, 22, 10), at(2027, 3, 29, 10)])
        expect(one_offs.map(&:start_time)).to eq([at(2027, 3, 8, 14)])
      end

      it "takes the occurrence nearest the posted start when the times are as filled" do
        save_this("", at(2027, 3, 8, 9), at(2027, 3, 8, 11), keep: true)

        expect(occurrences).to eq([first, at(2027, 3, 15, 10), at(2027, 3, 22, 10), at(2027, 3, 29, 10)])
        expect(one_offs.map { |record| times(record) }).to eq([[at(2027, 3, 8, 10), at(2027, 3, 8, 11)]])
      end
    end

    describe "refusals" do
      let(:gone) do
        "This entry is no longer on that day and time, so nothing was changed. " \
          "Refresh the page to see the current calendar."
      end

      def expect_refused(message = gone)
        expect(flash[:alert]).to eq(message)
        expect(flash[:notice]).to be_nil
      end

      { "a date the series has no occurrence on" => "2027-03-09T15:00:00Z",
        "another time of an occurrence's date" => "2027-03-08T16:00:00Z" }.each do |label, opened|
        it "changes nothing when the dialog names #{label}" do
          expect { save_this(opened, at(2027, 3, 9, 10), at(2027, 3, 9, 11)) }.not_to(change { snapshot })

          expect_refused
          expect(enqueued_jobs).to be_empty
        end
      end

      it "changes nothing when the dialog names no time at all" do
        expect { save_this("Monday-ish", at(2027, 3, 9, 10), at(2027, 3, 9, 11)) }.not_to(change { snapshot })

        expect_refused("Start date is required.")
        expect(enqueued_jobs).to be_empty
      end

      it "says in French that the day is gone" do
        save_this("2027-03-09T15:00:00Z", at(2027, 3, 9, 10), at(2027, 3, 9, 11), locale: "fr")

        expect_refused("Cette entrée n'est plus à ce jour et à cette heure : " \
                       "rien n'a été modifié. " \
                       "Actualisez la page pour voir le calendrier à jour.")
      end

      it "changes nothing when the occurrence was deleted meanwhile" do
        series.update!(recurrence_rule: "#{rule}\nEXDATE:20270308T150000Z")

        expect { save_this(at(2027, 3, 8, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11)) }.not_to(change { snapshot })
        expect_refused
      end

      it "changes nothing when the occurrence is deleted while the form is being saved" do
        deleted = "#{rule}\nEXDATE:20270308T150000Z"
        deleting = lambda do |original, *args, **options|
          original.call(*args, **options).tap { series.update_column(:recurrence_rule, deleted) }
        end
        allow_any_instance_of(series.class).to receive(:occurrence_after_update).and_wrap_original(&deleting)
        save_this(at(2027, 3, 8, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11))

        expect_refused
        expect(snapshot).to eq([deleted, []])
        expect(enqueued_jobs).to be_empty
      end

      it "makes one one-off when the form is sent twice" do
        2.times { save_this(at(2027, 3, 8, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11)) }

        # the first save's notice is still there, its redirect not having been followed
        expect(flash[:alert]).to eq(gone)
        expect(one_offs.size).to eq(1)
        expect(series.reload.recurrence_rule.scan("EXDATE").size).to eq(1)
      end
    end

    # The stored rule can no longer be expanded, so the save refuses it, as before.
    it "answers a series whose stored rule no longer validates with its validation message" do
      series.update_column(:recurrence_rule, "DTSTART:20270301T150000Z\nRRULE:FREQ=HOURLY;COUNT=3")

      expect { save_this(at(2027, 3, 1, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11)) }.not_to(change { snapshot })
      expect(flash[:alert]).to include("must repeat daily, weekly, monthly or yearly")
    end
  end

  describe "on the admin calendar" do
    let(:space) { create(:space) }
    let(:admin) { create(:user, :admin, booking_approval: true) }
    let!(:series) do
      create(:event, space: space, created_by: admin, draft: false, event_type: "meeting",
                     start_time: first, end_time: last, recurrence_rule: rule)
    end
    let(:path) { admin_event_path(series) }
    let(:fields_key) { :event }
    let(:fields) { { event_type: "meeting", title: "Moved", space_id: space.id } }
    let(:saved_notice) { "This event occurrence updated successfully." }

    before { post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" } }

    it_behaves_like "one occurrence changed from the dialog" do
      it "records who changed the series" do
        save_this(at(2027, 3, 8, 10), at(2027, 3, 9, 10), at(2027, 3, 9, 11))

        expect(series.reload.updated_by).to eq(admin)
      end
    end
  end

  describe "on the staff unavailabilities page" do
    let(:staff) { create(:user, :staff) }
    let!(:series) do
      create(:staff_unavailability, user: staff, start_time: first, end_time: last, recurrence_rule: rule)
    end
    let(:path) { staff_unavailability_path(series) }
    let(:fields_key) { :staff_unavailability }
    let(:fields) { { title: "Moved", description: "" } }
    let(:saved_notice) { "This occurrence updated successfully." }

    before { post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" } }

    it_behaves_like "one occurrence changed from the dialog"
  end
end
