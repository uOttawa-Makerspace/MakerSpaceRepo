# frozen_string_literal: true

require "rails_helper"

# Event model basics: validations, display_title and the queueing of Google
# Calendar pushes (the model has no Google callbacks; the jobs are specced
# under spec/jobs/google_calendar).

RSpec.describe Event, type: :model do
  let(:space) { create(:space) }
  let(:creator) { create(:user, :staff) }

  def build_event(attrs = {})
    build(:event, { space: space, created_by: creator,
                    start_time: Time.utc(2027, 4, 1, 14, 0),
                    end_time: Time.utc(2027, 4, 1, 15, 0) }.merge(attrs))
  end

  describe "last editor" do
    it "is optional" do
      expect(build_event).to be_valid
      expect(build_event.updated_by).to be_nil
    end

    it "is a user, kept apart from the creator" do
      editor = create(:user, :admin)
      event = create(:event, space: space, created_by: creator, updated_by: editor)
      expect(event.reload).to have_attributes(created_by: creator, updated_by: editor)
    end
  end

  describe "#unpublish" do
    let(:admin) { create(:user, :admin) }

    it "makes the event a draft, clears its Google ids, records who did it and queues nothing" do
      event = create(:event, space: space, created_by: creator, draft: false, google_event_id: "abc", google_calendar_id: "cal")
      expect { expect(event.unpublish(by: admin)).to be(true) }.not_to have_enqueued_job
      expect(event.reload).to have_attributes(draft: true, google_event_id: nil, google_calendar_id: nil, updated_by: admin)
    end

    it "returns false and keeps the event published when it cannot be saved" do
      event = create(:event, space: space, created_by: creator, draft: false, google_event_id: "abc")
      allow(event).to receive(:update).and_return(false)
      expect(event.unpublish(by: admin)).to be(false)
      expect(event.reload).to have_attributes(draft: false, google_event_id: "abc")
    end
  end

  describe "#publish" do
    let(:admin) { create(:user, :admin) }

    it "makes a draft live, records who did it, keeps its creator and queues nothing" do
      event = create(:event, :draft, space: space, created_by: creator)
      expect { expect(event.publish(by: admin)).to be(true) }.not_to have_enqueued_job
      expect(event.reload).to have_attributes(draft: false, updated_by: admin, created_by: creator)
    end

    it "returns false and keeps the draft when its stored rule no longer validates" do
      event = create(:event, :draft, space: space, created_by: creator)
      event.update_column(:recurrence_rule, "DTSTART:20270401T140000Z\nRRULE:FREQ=MINUTELY")
      expect(event.reload.publish(by: admin)).to be(false)
      expect(event.reload.draft).to be(true)
    end
  end

  describe "validations" do
    it "is valid with the factory defaults" do
      expect(build_event).to be_valid
    end

    it "requires start_time, end_time, created_by, space and event_type" do
      event = described_class.new
      expect(event).not_to be_valid
      expect(event.errors.attribute_names)
        .to include(:start_time, :end_time, :event_type, :created_by, :space)
    end

    {
      en: ["Created by must exist", "Space must exist"],
      fr: ["Créé par doit exister", "Espace doit exister"]
    }.each do |locale, messages|
      it "names a missing creator and space in #{locale}" do
        event = build_event(created_by: nil, space: nil)
        I18n.with_locale(locale) { event.validate }
        I18n.with_locale(locale) { expect(event.errors.full_messages).to eq(messages) }
      end
    end

    it "requires the start to be before the end" do
      event = build_event(end_time: Time.utc(2027, 4, 1, 14, 0))
      expect(event).not_to be_valid
      expect(event.errors[:start_time]).to eq(["must be before the end time"])
    end

    it "requires a training for a published training event only" do
      expect(build_event(event_type: "training", draft: false)).not_to be_valid
      expect(build_event(event_type: "training", draft: false).tap(&:valid?).errors[:training_id])
        .to eq(["This field is required."])
      expect(build_event(event_type: "training", draft: true)).to be_valid
      expect(build_event(event_type: "training", draft: false, training: create(:training))).to be_valid
    end

    it "requires BYDAY for a weekly recurrence rule" do
      event = build_event(recurrence_rule: "DTSTART:20270401T140000Z\nRRULE:FREQ=WEEKLY;COUNT=3")
      expect(event).not_to be_valid
      expect(event.errors[:recurrence_rule]).to eq(["must include days of the week when using weekly frequency"])
      event.recurrence_rule = "DTSTART:20270401T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=TH;COUNT=3"
      expect(event).to be_valid
    end
  end

  describe "associations" do
    it "destroys its assignments and exposes the assigned users" do
      event = create(:event, space: space, created_by: creator)
      staff = create(:user, :staff)
      create(:event_assignment, event: event, user: staff)
      expect(event.users).to eq([staff])
      expect { event.destroy }.to change(EventAssignment, :count).by(-1)
    end
  end

  describe "#display_title" do
    it "returns the plain title when it is not the capitalized event type" do
      event = build_event(title: "Board meeting")
      expect(event.display_title).to eq("Board meeting")
    end

    it "prefixes drafts with the pencil marker unless asked not to" do
      event = build_event(title: "Board meeting", draft: true)
      expect(event.display_title).to eq("✎ Board meeting")
      expect(event.display_title(include_draft_indicator: false)).to eq("Board meeting")
    end

    it "keeps the event-type title when nobody is assigned" do
      expect(create(:event, space: space, created_by: creator, title: "Meeting").display_title).to eq("Meeting")
    end

    it "names the assigned staff for a default-titled event" do
      event = create(:event, space: space, created_by: creator, title: "Meeting")
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Bo Two"))
      expect(event.reload.display_title).to eq("Meeting for Alex One, Bo Two")
    end

    it "builds the training title from the training, course and language" do
      training = create(:training, name_en: "Laser 101")
      event = create(:event, :training, space: space, created_by: creator, title: "Training",
                                        training: training, language: "FR")
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      expect(event.reload.display_title)
        .to eq("Laser 101 (#{event.course_name.name} - FR) for Alex One")
    end

    it "leaves out an assignment whose user is gone from a default-titled event" do
      event = create(:event, space: space, created_by: creator, title: "Meeting")
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      orphan = create(:event_assignment, event: event, user: create(:user, :staff))
      orphan.update_column(:user_id, nil)
      expect(event.reload.display_title).to eq("Meeting for Alex One")
    end

    it "leaves a missing course or language out of a training title, and marks a draft unless asked not to" do
      event = create(:event, :training, space: space, created_by: creator, training: create(:training, name_en: "Laser 101"),
                                        course_name: create(:course_name, name: "GNG1103"), language: nil, draft: true)
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      event.reload
      expect(event.display_title).to eq("✎ Laser 101 (GNG1103) for Alex One")
      expect(event.display_title(include_draft_indicator: false)).to eq("Laser 101 (GNG1103) for Alex One")
      event.update_columns(course_name_id: nil, language: "French")
      expect(event.reload.display_title(include_draft_indicator: false)).to eq("Laser 101 (French) for Alex One")
    end

    it "leaves out an assignment whose user is gone from a training title" do
      event = create(:event, :training, space: space, created_by: creator, title: "Training",
                                        training: create(:training, name_en: "Laser 101"), language: nil, course_name: nil)
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      orphan = create(:event_assignment, event: event, user: create(:user, :staff))
      orphan.update_column(:user_id, nil)
      expect(event.reload.display_title).to eq("Laser 101 for Alex One")
    end

    it "falls back to the word Training when the training is missing" do
      event = create(:event, space: space, created_by: creator, event_type: "training", title: "Training", draft: true)
      create(:event_assignment, event: event, user: create(:user, :staff, name: "Alex One"))
      expect(event.reload.display_title).to eq("✎ Training for Alex One")
    end
  end

  describe "#title_alone" do
    let(:alex) { create(:user, :staff, name: "Alex One") }

    def titled(title, **attributes)
      create(:event, space: space, created_by: creator, title: title, **attributes).tap do |event|
        create(:event_assignment, event: event, user: alex)
      end.reload
    end

    it "is a title that names the assignees without them, with the marker of a draft" do
      training = create(:training, name_en: "Laser 101")
      lesson = titled("Training", event_type: "training", training: training, course_name: nil, language: "French",
                                  draft: true)

      expect(titled("Meeting").title_alone).to eq("Meeting")
      expect(lesson.display_title).to eq("✎ Laser 101 (French) for Alex One")
      expect(lesson.title_alone).to eq("✎ Laser 101 (French)")
    end

    it "is the whole title where it names nobody" do
      expect(titled("Sale for Alex One").title_alone).to eq("Sale for Alex One")
      expect(titled("Board", draft: true).title_alone).to eq("✎ Board")
      expect(create(:event, space: space, created_by: creator, title: "Meeting").title_alone).to eq("Meeting")
    end
  end

  describe "Google Calendar" do
    it "does not call Google when an event is saved or destroyed" do
      expect(GoogleCalendar::EventPublisher).not_to receive(:service)
      event = build_event(draft: false, google_event_id: "abc123")
      event.save!
      event.update!(title: "Changed")
      event.destroy
      expect(GoogleCalendar::EventPushJob).not_to have_been_enqueued
      expect(GoogleCalendar::EventDeleteJob).not_to have_been_enqueued
    end

    describe "#push_to_google_later",
             mutant_expression: ["Event#assign_google_event_id", "Event#push_to_google_later"] do
      it "stores a Google id on a new event and queues one push" do
        event = create(:event, space: space, created_by: creator, google_event_id: nil)
        event.push_to_google_later
        expect(event.reload.google_event_id).to match(/\A[0-9a-v]{32}\z/)
        expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(event.id).exactly(:once)
      end

      it "records the push as pending and keeps it when the queue is down" do
        event = create(:event, space: space, created_by: creator, google_event_id: "abc123")
        allow(GoogleCalendar::EventPushJob).to receive(:perform_later).and_raise(ActiveRecord::ConnectionNotEstablished)
        expect { event.push_to_google_later }.not_to raise_error
        expect(GoogleCalendar::PendingChange.where(action: "push", event_id: event.id)).to exist
      end

      it "keeps the id an event already has" do
        event = create(:event, space: space, created_by: creator, google_event_id: "abc123")
        event.push_to_google_later
        expect(event.reload.google_event_id).to eq("abc123")
      end

      it "treats an empty id as none" do
        event = create(:event, space: space, created_by: creator, google_event_id: "")
        event.push_to_google_later
        expect(event.reload.google_event_id).to be_present
      end

      it "queues nothing for a draft" do
        event = create(:event, :draft, space: space, created_by: creator, google_event_id: nil)
        event.push_to_google_later
        expect(GoogleCalendar::EventPushJob).not_to have_been_enqueued
        expect(event.reload.google_event_id).to be_nil
      end

      it "gives an id to that event only, and leaves the record unchanged" do
        event = create(:event, google_event_id: nil)
        other = create(:event, google_event_id: nil)

        event.push_to_google_later

        expect(event.google_event_id).to eq(event.class.find(event.id).google_event_id)
        expect(event.google_event_id).to match(/\A\h{32}\z/)
        expect(event).not_to be_changed
        expect(other.reload.google_event_id).to be_nil
      end

      it "takes the id already stored when the record was read before it got one" do
        event = create(:event, google_event_id: nil)
        described_class.where(id: event.id).update_all(google_event_id: "stored") # another process

        event.push_to_google_later

        expect(event.google_event_id).to eq("stored")
        expect(event.reload.google_event_id).to eq("stored")
      end
    end

    describe "#google_calendar" do
      it "is the recorded calendar when there is one, else the calendar of the space" do
        event = build_event
        expect(event.google_calendar).to eq("c_hbktsseobsqd92u5rufsjbcok8@group.calendar.google.com")
        event.google_calendar_id = "recorded@group.calendar.google.com"
        expect(event.google_calendar).to eq("recorded@group.calendar.google.com")
      end
    end

    describe ".remove_from_google_later" do
      it "queues the removal with the Google id and the calendar id" do
        described_class.remove_from_google_later(
          Event::GoogleCopy.new("abc123", "c_hbktsseobsqd92u5rufsjbcok8@group.calendar.google.com", 7)
        )
        expect(GoogleCalendar::EventDeleteJob).to have_been_enqueued
          .with("abc123", "c_hbktsseobsqd92u5rufsjbcok8@group.calendar.google.com", 7)
      end

      it "queues nothing without a Google id" do
        described_class.remove_from_google_later(Event::GoogleCopy.new(nil, "cal", 7))
        described_class.remove_from_google_later(Event::GoogleCopy.new("", "cal", 7))
        expect(GoogleCalendar::EventDeleteJob).not_to have_been_enqueued
      end

      it "picks the MTC and Makerspace calendars by space name" do
        expect(GoogleCalendar::EventPublisher.calendar_id_for(create(:space, name: "MTC")))
          .to eq("c_f6jqt6dcoj7iovfa88a52nh9c4@group.calendar.google.com")
        expect(GoogleCalendar::EventPublisher.calendar_id_for(create(:space, name: "Makerspace")))
          .to eq("c_g1bk6ctpenjeko2dourrr0h6pc@group.calendar.google.com")
      end
    end
  end

  describe "#feed_row" do
    let(:alex) { create(:user, :staff, name: "Alex One") }
    let(:blair) { create(:user, :staff, name: "Blair Two") }

    it "shows the draft marker in the title, the training and language, and an assignment without a user" do
      event = create(:event, :training, space: space, created_by: creator, title: "Board", draft: true,
                                        language: "French")
      create(:event_assignment, event: event, user: alex).update_column(:user_id, nil)

      row = event.reload.feed_row({})

      expect(row[:title]).to eq("✎ Board")
      expect(row[:extendedProps]).to include(trainingId: event.training_id, language: "French", name: "Training",
                                             course_name: event.course_name, assignedUsers: [{ id: nil, name: nil }])
    end

    it "is all day for whole days" do
      event = build_event(start_time: Time.zone.local(2027, 3, 14), end_time: Time.zone.local(2027, 3, 15))
      row = event.feed_row({})
      expect(row[:allDay]).to be(true)
      expect(row.values_at(:start, :end)).to eq(["2027-03-14T00:00:00-05:00", "2027-03-15T00:00:00-04:00"])
    end

    # The staff hours add these up: the hours that pass, not those between the two clock faces.
    { "a one-off over 2:00 as the clocks go forward" => [[3, 14, 1], [3, 14, 4], 2.0],
      "a one-off over 2:00 as the clocks go back" => [[11, 7, 1], [11, 7, 4], 4.0],
      "a whole day" => [[4, 6], [4, 7], 24.0],
      "the day the clocks go forward" => [[3, 14], [3, 15], 23.0],
      "the day they go back" => [[11, 7], [11, 8], 25.0] }.each do |name, (from, to, hours)|
      it "says how long #{name} lasts" do
        event = build_event(start_time: Time.zone.local(2027, *from), end_time: Time.zone.local(2027, *to))

        expect(event.feed_row({})[:extendedProps][:hours]).to eq(hours)
      end
    end

    it "draws a one-off event with no assignee as unassigned on grey" do
      event = create(:event, space: space, created_by: creator, event_type: "shift", title: "Desk", description: "Front",
                             start_time: Time.utc(2027, 4, 1, 14), end_time: Time.utc(2027, 4, 1, 15))
      expect(event.feed_row({})).to eq(
        id: "event-#{event.id}", title: "Desk", start: "2027-04-01T10:00:00-04:00", end: "2027-04-01T11:00:00-04:00",
        allDay: false,
        extendedProps: { name: "Shift", draft: false, description: "Front", eventType: "shift",
                         titleAlone: "Desk", hours: 1.0, trainingId: nil,
                         language: nil, course_name: nil, assignedUsers: [{ id: 0, name: "Unassigned" }],
                         background: "linear-gradient(to right, #bbb 0.0%, #bbb 100.0%);" }
      )
    end

    it "stripes each assignee's colour, grey for one without, and fades a draft" do
      event = create(:event, :draft, space: space, created_by: creator, start_time: Time.utc(2027, 4, 1, 14),
                                     end_time: Time.utc(2027, 4, 1, 15))
      create(:event_assignment, event: event, user: alex)
      create(:event_assignment, event: event, user: blair)
      row = event.reload.feed_row(alex.id => "#ff0000")
      expect(row[:extendedProps][:assignedUsers]).to eq([{ id: alex.id, name: "Alex One" }, { id: blair.id, name: "Blair Two" }])
      expect(row[:extendedProps][:background])
        .to eq("linear-gradient(to right, #ff0000 0.0%, #ff0000 50.0%, #bbb 50.0%, #bbb 100.0%); opacity: 0.8;")
    end

  end

  describe "#feed_rows (the rows of the admin calendar in a window)" do
    let(:week) { CalendarWindow.new(Time.zone.local(2027, 5, 9), Time.zone.local(2027, 5, 16)) }

    def series_event(rule)
      create(:event, space: space, created_by: creator, start_time: Time.utc(2027, 5, 5, 13),
                     end_time: Time.utc(2027, 5, 5, 14, 30), recurrence_rule: rule)
    end

    it "gives a series one row for each occurrence in the window, all with the event's id, and its repeat" do
      event = series_event("DTSTART:20270505T130000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE,FR\nEXDATE:20270512T130000Z")

      rows = event.feed_rows(week, {})

      expect(rows).to eq([event.feed_row({}).merge(start: "2027-05-14T09:00:00-04:00", end: "2027-05-14T10:30:00-04:00",
                                                   extendedProps: event.feed_row({})[:extendedProps].merge(
                                                     series: { frequency: "WEEKLY", weekdays: %w[WE FR], until: nil },
                                                     occurrenceStart: "2027-05-14T13:00:00Z"
                                                   ))])
    end

    it "keeps a timed series' clock times on the nights the clocks change, and counts the real hours" do
      start = Time.zone.local(2027, 2, 28)
      event = create(:event, space: space, created_by: creator, start_time: start, end_time: start + 8.hours,
                             recurrence_rule: "DTSTART:20270228T050000Z\nRRULE:FREQ=WEEKLY;BYDAY=SU")
      nights = CalendarWindow.new(Time.zone.local(2027, 3, 14), Time.zone.local(2027, 3, 15))

      row = event.feed_rows(nights, {}).sole

      expect(row[:end]).to eq("2027-03-14T08:00:00-04:00")
      expect(row[:extendedProps][:hours]).to eq(7.0)
    end

    it "gives each day of a whole-day series the length of that day" do
      start = Time.zone.local(2027, 3, 7)
      event = create(:event, space: space, created_by: creator, start_time: start, end_time: start.tomorrow,
                             recurrence_rule: "DTSTART:20270307T050000Z\nRRULE:FREQ=WEEKLY;BYDAY=SU")
      weeks = CalendarWindow.new(start, Time.zone.local(2027, 3, 22))

      rows = event.feed_rows(weeks, {})

      expect(rows.map { |row| row[:extendedProps][:hours] }).to eq([24.0, 23.0, 24.0])
    end

    it "gives a one-off event its own row whatever the window" do
      event = build_event(recurrence_rule: "")

      expect(event.feed_rows(week, {})).to eq([event.feed_row({})])
    end

    it "draws the occurrences in the staff's colours" do
      event = series_event("DTSTART:20270505T130000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE")
      staff = create(:user, :staff)
      create(:event_assignment, event: event, user: staff)

      row = event.feed_rows(week, { staff.id => "#ffd700" }).sole

      expect(row.dig(:extendedProps, :background)).to include("#ffd700")
    end

    ["RRULE:FREQ=NOPE", "RRULE:FREQ=HOURLY", "RRULE:FREQ=DAILY\nEXDATE:20271399"].each do |rule|
      it "draws a series stored as #{rule.inspect}, which cannot be expanded, once at its own start, says so and reports it" do
        event = series_event("RRULE:FREQ=DAILY")
        event.update_column(:recurrence_rule, rule)
        reported = []
        subscriber = Object.new
        subscriber.define_singleton_method(:report) do |_error, handled:, severity:, context:, **|
          reported << [handled, severity, context]
        end
        Rails.error.subscribe(subscriber)

        rows = event.feed_rows(week, {})
        Rails.error.unsubscribe(subscriber)

        row = event.feed_row({})
        expect(rows).to eq([row.merge(extendedProps: row[:extendedProps].merge(unreadableSeries: true))])
        expect(reported).to include([true, :warning, hash_including(event_id: event.id)])
      end
    end
  end

  # A stored repeat rule that is no longer valid, so the event can be saved only until it is published.
  def with_unpublishable_rule(event)
    event.tap { |row| row.update_column(:recurrence_rule, "DTSTART:20270402T140000Z\nRRULE:FREQ=MINUTELY") }
  end

  describe ".publish_drafts" do
    let(:editor) { create(:user, :admin) }
    let(:range) { Time.utc(2027, 4, 1)..Time.utc(2027, 4, 3) }

    it "leaves an event that is already live alone" do
      live = create(:event, space: space, created_by: creator,
                            start_time: Time.utc(2027, 4, 2, 14), end_time: Time.utc(2027, 4, 2, 15))

      published, failed = described_class.publish_drafts(space.id, range, by: editor)

      expect([published, failed]).to eq([[], []])
      expect(live.reload.updated_by).to be_nil
    end

    def draft(**attrs)
      create(:event, :draft, space: space, created_by: creator, start_time: Time.utc(2027, 4, 2, 14),
                             end_time: Time.utc(2027, 4, 2, 15), **attrs)
    end

    def broken_draft(**attrs) = with_unpublishable_rule(draft(**attrs))

    it "publishes the space's drafts in the range as the editor and returns them, leaving the others as they were" do
      first = draft
      second = draft(title: "Second")
      outside = draft(start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15))
      elsewhere = create(:event, :draft, space: create(:space), created_by: creator, start_time: Time.utc(2027, 4, 2, 14),
                                         end_time: Time.utc(2027, 4, 2, 15))

      published, failed = described_class.publish_drafts(space.id, range, by: editor)

      expect(published).to contain_exactly(first, second)
      expect(failed).to be_empty
      expect([first, second].map { |event| event.reload.attributes.slice("draft", "updated_by_id") })
        .to all(eq("draft" => false, "updated_by_id" => editor.id))
      expect([outside, elsewhere].map { |event| event.reload.draft }).to eq([true, true])
    end

    it "publishes none of the drafts when one cannot be saved, and returns every one that could not be" do
      good = draft
      broken = broken_draft(title: "Broken")
      also_broken = broken_draft(title: "Also broken")

      published, failed = described_class.publish_drafts(space.id, range, by: editor)

      expect(published).to be_empty
      expect(failed).to contain_exactly(broken, also_broken)
      expect(failed.map { |event| event.errors[:recurrence_rule] }).to all(be_present)
      expect([good, broken, also_broken].map { |event| event.reload.attributes.slice("draft", "updated_by_id") })
        .to all(eq("draft" => true, "updated_by_id" => nil))
    end

    it "still publishes none of them when the caller is already inside a transaction" do
      good = draft
      broken_draft

      described_class.transaction do
        published, = described_class.publish_drafts(space.id, range, by: editor)
        expect(published).to be_empty
        expect(described_class.where(id: good.id, draft: false)).to be_empty
      end

      expect(good.reload.draft).to be(true)
    end
  end

  describe "#publish" do
    it "makes one draft live as the editor, or answers false and leaves it a draft" do
      editor = create(:user, :admin)
      event = create(:event, :draft, space: space, created_by: creator)
      broken = with_unpublishable_rule(create(:event, :draft, space: space, created_by: creator))

      expect(event.publish(by: editor)).to be(true)
      expect(broken.publish(by: editor)).to be(false)
      expect(event.reload).to have_attributes(draft: false, updated_by: editor)
      expect(broken.reload).to have_attributes(draft: true, updated_by_id: nil)
    end
  end

  describe "a stored repeat rule with an unreadable start" do
    let(:bad_rule) { "DTSTART;TZID=Nowhere/Land:20270401T100000\nRRULE:FREQ=DAILY" }

    it "still saves an unrelated change, but validates a changed rule" do
      event = build_event.tap(&:save!)
      event.update_column(:recurrence_rule, bad_rule)
      event.reload
      expect(event.update(title: "Renamed")).to be(true)
      expect(event.update(recurrence_rule: "#{bad_rule}\nEXDATE:20270402T140000Z")).to be(false)
      expect(event.errors[:recurrence_rule]).to eq([RecurrenceRuleValidator::UNPARSEABLE])
    end
  end
end

RSpec.describe Event, ".types_in", type: :model do
  it "lists the event types stored for a space, alphabetical, once each" do
    space = create(:space)
    create(:event, space: space, event_type: "shift")
    create(:event, space: space, event_type: "meeting")
    create(:event, space: space, event_type: "shift")
    create(:event, event_type: "other")

    expect(described_class.types_in(space.id)).to eq(%w[meeting shift])
  end
end

RSpec.describe Event, "staff writes", type: :model do
  let(:space) { create(:space) }
  let(:creator) { create(:user, :staff) }
  let(:staff) { create(:user, :staff) }
  let(:attributes) do
    { title: "Shift", event_type: "meeting", space_id: space.id, created_by_id: creator.id,
      start_time: Time.utc(2027, 4, 1, 10), end_time: Time.utc(2027, 4, 1, 11) }
  end

  def choice(ids, shown: nil) = Event::StaffChoice.new(chosen: ids, shown: shown)

  it "creates the event with its staff" do
    event = described_class.create_with_staff!(attributes, [staff.id])
    expect(event).to be_persisted
    expect(event.users).to eq([staff])
  end

  it "keeps neither the event nor the staff when one staff member is refused" do
    expect { described_class.create_with_staff!(attributes, [staff.id, 0]) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(described_class.count).to eq(0)
    expect(EventAssignment.count).to eq(0)
  end

  it "changes the staff on update, and keeps the old staff when the new ones are refused" do
    event = described_class.create_with_staff!(attributes, [staff.id])
    other = create(:user, :staff)
    event.update_with_staff!({ title: "Renamed" }, choice([other.id], shown: [staff.id]))
    expect(event.reload.users).to eq([other])
    expect { event.update_with_staff!({ title: "Again" }, choice([0], shown: [other.id])) }
      .to raise_error(ActiveRecord::RecordInvalid)
    expect(event.reload).to have_attributes(title: "Renamed")
    expect(event.users).to eq([other])
  end

  it "gives somebody named twice one assignment" do
    event = described_class.create_with_staff!(attributes, [staff.id, staff.id])

    expect(event.event_assignments.pluck(:user_id)).to eq([staff.id])
  end

  it "assigns somebody another event has too" do
    2.times { described_class.create_with_staff!(attributes, [staff.id]) }

    expect(EventAssignment.pluck(:user_id)).to eq([staff.id, staff.id])
  end

  describe "#update_with_staff!" do
    let(:event) { described_class.create_with_staff!(attributes, [staff.id]) }
    let(:other) { create(:user, :staff) }

    def assignments = EventAssignment.where(event_id: event.id).order(:id).pluck(:id, :user_id)

    it "takes off who was shown and is not chosen any more, and keeps the assignment of everybody else" do
      unseen = create(:event_assignment, event: event, user: other)

      event.update_with_staff!({}, choice([], shown: [staff.id]))

      expect(assignments).to eq([[unseen.id, other.id]])
    end

    it "gives one assignment to who is chosen anew, and none to who was assigned already" do
      kept = assignments

      event.update_with_staff!({}, choice([other.id, staff.id, other.id], shown: []))

      expect(assignments.first).to eq(kept.sole)
      expect(assignments.map(&:last)).to eq([staff.id, other.id])
    end

    it "does not bring back who was taken off since the dialog opened" do
      event.event_assignments.destroy_all

      event.update_with_staff!({}, choice([staff.id, other.id], shown: [staff.id]))

      expect(assignments.map(&:last)).to eq([other.id])
    end

    it "takes off only the space's present staff when the page does not say whom it showed" do
      create(:staff_space, user: other, space: space)
      create(:event_assignment, event: event, user: other)

      event.update_with_staff!({}, choice([creator.id]))

      expect(assignments.map(&:last)).to eq([staff.id, creator.id])
    end

    it "compares with the staff of the space the event was in" do
      create(:staff_space, user: staff, space: space)

      event.update_with_staff!({ space_id: create(:space).id }, choice([]))

      expect(assignments).to be_empty
    end

    it "writes only what differs from the event as it was loaded, so another save made since then stands" do
      loaded = described_class.find(event.id)
      moved = { start_time: Time.utc(2027, 4, 1, 12), end_time: Time.utc(2027, 4, 1, 13) }
      described_class.find(event.id).update!(moved)

      posted = { title: "Renamed", start_time: loaded.start_time, end_time: loaded.end_time }
      loaded.update_with_staff!(posted, choice([]))

      expect(event.reload).to have_attributes(title: "Renamed", **moved)
    end

    it "says so when the event is gone" do
      loaded = described_class.find(event.id)
      event.destroy!

      expect { loaded.update_with_staff!({}, choice([])) }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "leaves an assignment without a person as it is" do
      create(:event_assignment, event: event, user: other).update_columns(user_id: nil)

      event.update_with_staff!({}, choice([], shown: [staff.id]))

      expect(assignments.map(&:last)).to eq([nil])
    end
  end

  it "destroys the drafts in the range together and hands back their Google copies" do
    first = create(:event, :draft, space: space, google_event_id: "g1",
                                   start_time: Time.utc(2027, 4, 1, 10), end_time: Time.utc(2027, 4, 1, 11))
    create(:event, space: space, start_time: Time.utc(2027, 4, 1, 12), end_time: Time.utc(2027, 4, 1, 13))
    range = Time.utc(2027, 4, 1)..Time.utc(2027, 4, 2)
    copies = described_class.destroy_drafts!(space.id, range)
    expect(copies).to eq([Event::GoogleCopy.new("g1", first.google_calendar, first.id)])
    expect(described_class.count).to eq(1)
  end
end

RSpec.describe Event, "event_type values", type: :model do
  # The values the database check on events.event_type allows.
  it "accepts every value the database allows" do
    ["shift", "training", "meeting", "other", "unavailability"].each do |value|
      record = build(:event, event_type: value)
      record.valid?
      expect(record.errors[:event_type]).to be_empty, "expected #{value.inspect} to be accepted"
    end
  end

  it "reports a blank type as required only" do
    record = build(:event, event_type: "")
    expect(record).not_to be_valid
    expect(record.errors.details[:event_type]).to eq([{ error: :blank }])
  end

  it "refuses any other value with a message in English and French" do
    record = build(:event, event_type: "party")
    expect(record).not_to be_valid
    expect(record.errors.full_messages_for(:event_type)).to eq(["Event type must be one of the types the calendar offers"])
    I18n.with_locale(:fr) do
      record.valid?
      expect(record.errors.full_messages_for(:event_type)).to eq(["Type d'événement doit être l'un des types proposés par le calendrier"])
    end
  end
end

RSpec.describe Event, ".preload_title_trainings", type: :model do
  it "loads the training and course only of the trainings whose title names the assignees" do
    titled = create(:event, :training, title: "Training")
    create(:event_assignment, event: titled)
    renamed = create(:event, :training, title: "Laser morning")
    create(:event_assignment, event: renamed)
    unassigned = create(:event, :training, title: "Training")
    meeting = create(:event, title: "Meeting")
    create(:event_assignment, event: meeting)
    events = described_class.where(id: [titled, renamed, unassigned, meeting]).order(:id).to_a

    described_class.preload_title_trainings(events)

    loaded = events.map { |event| [event.association(:training).loaded?, event.association(:course_name).loaded?] }
    expect(loaded).to eq([[true, true], [false, false], [false, false], [false, false]])
    names = [titled.training.name, titled.course_name.name]
    expect(events.first.display_title).to start_with("#{names[0]} (#{names[1]} - English) for ")
  end
end

RSpec.describe Event, "#titled_by_assignees?", type: :model do
  it "is only for an event left at its type's name that has someone assigned" do
    event = create(:event, title: "Meeting")
    expect(event.titled_by_assignees?).to be(false)

    create(:event_assignment, event: event)
    expect(event.reload.titled_by_assignees?).to be(true)

    event.title = "Board"
    expect(event.titled_by_assignees?).to be(false)
  end
end

RSpec.describe Event, ".feed_range_too_long?", type: :model do
  let(:from) { RecurrenceRule::ZONE.local(2027, 3, 1) }

  it "allows the longest span plus the hour a clock change can add, and no more" do
    limit = from + (Event::MAX_FEED_RANGE + 1.hour).to_i # seconds, not calendar days

    expect(described_class.feed_range_too_long?(from, from + 1.day)).to be(false)
    expect(described_class.feed_range_too_long?(from, limit)).to be(false)
    expect(described_class.feed_range_too_long?(from, limit + 1.second)).to be(true)
  end
end

RSpec.describe Event, "#split_occurrence!", type: :model do
  let(:staff) { create(:user, :staff) }
  def choice(ids, shown: nil) = Event::StaffChoice.new(chosen: ids, shown: shown)
  let(:editor) { create(:user, :admin) }
  let(:series) do
    create(:event, :recurring, start_time: Time.utc(2025, 5, 5, 15), end_time: Time.utc(2025, 5, 5, 16))
  end
  let(:excluded) { Time.utc(2025, 5, 12, 15) }
  let!(:rule) { "#{series.recurrence_rule}\nEXDATE:20250512T150000Z" }
  let(:replacement) { build(:event, space: series.space, title: "Moved") }

  it "gives the series the rule, records the editor and saves the replacement with its staff" do
    series.split_occurrence!(excluded, replacement, choice([staff.id]), by: editor)

    expect(series.reload).to have_attributes(recurrence_rule: rule, updated_by: editor)
    expect(replacement.reload.users).to eq([staff])
  end

  context "with people assigned to the series" do
    let(:shown) { create_list(:user, 2, :staff) }
    let(:deleted) { create(:user, :staff) }
    let(:unseen) { create(:user, :staff) }
    let!(:assigned) { [*shown, deleted, unseen].map { |user| create(:event_assignment, event: series, user: user) } }

    before { deleted.update_columns(deleted: true) }

    def assigned_to(event) = EventAssignment.where(event_id: event.id).order(:id).pluck(:user_id)

    it "gives the replacement the people the series would have after the same save, and leaves the series its own" do
      assigned.second.touch # a row written again lies last in the table: only the query can order them
      left = choice([shown.last.id, staff.id], shown: shown.map(&:id))
      series.split_occurrence!(excluded, replacement, left, by: editor)

      expect(assigned_to(replacement)).to eq([shown.last.id, deleted.id, unseen.id, staff.id])
      expect(EventAssignment.where(event_id: series.id).order(:id)).to eq(assigned)
    end

    it "takes off only the space's present staff when the page does not say whom it showed" do
      create(:staff_space, user: shown.first, space: series.space)

      series.split_occurrence!(excluded, replacement, choice([shown.last.id]), by: editor)

      expect(assigned_to(replacement)).to eq([shown.last.id, deleted.id, unseen.id])
    end

    it "does not bring back who was taken off since the dialog opened" do
      series.event_assignments.destroy_all

      series.split_occurrence!(excluded, replacement, choice(shown.map(&:id), shown: shown.map(&:id)), by: editor)

      expect(assigned_to(replacement)).to be_empty
    end

    it "gives one assignment for a person the series holds twice, and none for one without a person" do
      create(:event_assignment, event: series, user: unseen)
      assigned.first.update_columns(user_id: nil)

      series.split_occurrence!(excluded, replacement, choice([], shown: []), by: editor)

      expect(assigned_to(replacement)).to eq([shown.last.id, deleted.id, unseen.id])
    end

    it "gives nobody when the series' only assignment is without a person" do
      assigned.drop(1).each(&:destroy!)
      assigned.first.update_columns(user_id: nil)

      series.split_occurrence!(excluded, replacement, choice([], shown: []), by: editor)

      expect(assigned_to(replacement)).to be_empty
    end
  end

  it "says it saved, for the opened occurrence too" do
    saved = series.split_occurrence!(excluded, replacement, choice([staff.id]), by: editor, opened: excluded)
    expect(saved).to be(true)
  end

  it "says it saved when no opened occurrence is named" do
    expect(series.split_occurrence!(excluded, replacement, choice([]), by: editor)).to be(true)
  end

  it "keeps what was excluded from the series since it was loaded" do
    series
    Event.find(series.id).update!(recurrence_rule: "#{series.recurrence_rule}\nEXDATE:20250519T150000Z")

    series.split_occurrence!(excluded, replacement, choice([]), by: editor)

    expect(series.reload.recurrence_rule).to end_with("\nEXDATE:20250519T150000Z\nEXDATE:20250512T150000Z")
  end

  it "saves nothing when the opened occurrence was taken out since the series was loaded" do
    series
    Event.find(series.id).update!(recurrence_rule: rule)

    saved = series.split_occurrence!(excluded, replacement, choice([staff.id]), by: editor, opened: excluded)
    expect(saved).to be(false)
    expect(series.reload).to have_attributes(recurrence_rule: rule, updated_by: nil)
    expect(replacement).to be_new_record
  end

  it "keeps the series as it was, and no replacement, when a staff member is refused" do
    original = series.recurrence_rule

    expect { series.split_occurrence!(excluded, replacement, choice([0]), by: editor) }
      .to raise_error(ActiveRecord::RecordInvalid)

    expect(series.reload).to have_attributes(recurrence_rule: original, updated_by: nil)
    expect(described_class.where(title: "Moved")).to be_empty
  end
end

RSpec.describe Event, "#my_calendar_background", type: :model do
  let(:event) { create(:event) }

  it "is plain blue when nobody is assigned" do
    expect(event.my_calendar_background({})).to eq("#3788d8")
  end

  it "is the stripes of the assignees' colours, blue for one without a colour" do
    first, = create_list(:event_assignment, 2, event: event).map(&:user_id)

    expect(event.reload.my_calendar_background(first => "#ff0000"))
      .to eq("linear-gradient(to right, #ff0000 0.0%, #ff0000 50.0%, #3788d8 50.0%, #3788d8 100.0%);")
  end
end

RSpec.describe Event, "#google_calendar", type: :model do
  it "is the calendar of the space when the recorded one is empty, and the recorded one otherwise" do
    space = create(:space, name: "Makerspace")

    expect(build(:event, space: space, google_calendar_id: "").google_calendar)
      .to eq("c_g1bk6ctpenjeko2dourrr0h6pc@group.calendar.google.com")
    expect(build(:event, space: space, google_calendar_id: "recorded").google_calendar).to eq("recorded")
  end
end

RSpec.describe Event, ".destroy_drafts!", type: :model do
  let(:space) { create(:space) }
  let(:range) { Time.utc(2027, 4, 1)..Time.utc(2027, 4, 2) }

  def draft(**attributes)
    create(:event, :draft, space: space,
                           start_time: Time.utc(2027, 4, 1, 10), end_time: Time.utc(2027, 4, 1, 11), **attributes)
  end

  it "deletes only the space's one-off drafts that start in the range, oldest record first" do
    blank = draft(recurrence_rule: "", google_event_id: "g1")
    none = draft(google_event_id: "g2")
    kept = [draft(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=2"), draft(space: create(:space)),
            draft(start_time: Time.utc(2027, 4, 5, 10), end_time: Time.utc(2027, 4, 5, 11)), draft(draft: false)]

    copies = described_class.destroy_drafts!(space.id, range)

    expect(copies.map(&:event_id)).to eq([blank.id, none.id])
    expect(copies.map(&:google_event_id)).to eq(%w[g1 g2])
    expect(described_class.all).to match_array(kept)
  end
end

RSpec.describe Event, "#start_time_must_be_before_end_time", type: :model,
  mutant_expression: "ScheduleValidations#start_time_must_be_before_end_time" do
  it "says nothing about the order when a time is missing, and refuses equal or reversed times" do
    now = Time.utc(2027, 4, 1, 10)
    [[nil, now], [now, nil], [nil, nil]].each do |start_time, end_time|
      event = build(:event, start_time: start_time, end_time: end_time)
      event.valid?
      expect(event.errors.details[:start_time]).not_to include(error: :before_end_time), [start_time, end_time].inspect
    end

    [now, now - 1.minute].each do |end_time|
      event = build(:event, start_time: now, end_time: end_time)
      expect(event).not_to be_valid
      expect(event.errors.details[:start_time]).to eq([{ error: :before_end_time }])
    end

    expect(build(:event, start_time: now, end_time: now + 1.minute)).to be_valid
  end
end

RSpec.describe Event, "#check_recurrence_rule?", type: :model do
  it "is for a changed rule and for publishing a draft, not for going back to draft or another change" do
    event = create(:event, :draft)
    expect(event.check_recurrence_rule?).to be_falsey

    event.recurrence_rule = "RRULE:FREQ=DAILY"
    expect(event.check_recurrence_rule?).to be(true)

    event.reload.draft = false
    expect(event.check_recurrence_rule?).to be(true)

    live = create(:event)
    live.draft = true
    expect(live.check_recurrence_rule?).to be_falsey
    live.reload.title = "Other"
    expect(live.check_recurrence_rule?).to be_falsey
  end
end
