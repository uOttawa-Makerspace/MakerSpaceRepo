require "rails_helper"

RSpec.describe TapBoxLog, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  include_context "with test cable adapter"

  def response_double(body, content_type: nil)
    instance_double(Excon::Response, body: body, headers: content_type ? { "Content-Type" => content_type } : {})
  end

  it { should belong_to(:user).optional }
  it { should belong_to(:space).optional }
  it { should validate_presence_of(:event_type) }
  it { should validate_presence_of(:message) }
  it { should validate_inclusion_of(:event_type).in_array(TapBoxLog::EVENT_TYPES) }

  it "knows the seven event types" do
    expect(TapBoxLog::EVENT_TYPES).to eq(%w[card_tap sign_in sign_out error warning info membership_check])
  end

  describe ".log!" do
    it "persists a row with all the fields" do
      user = create(:user, :regular_user)
      space = create(:space)
      log = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "hi", card_number: "C1", user: user, space: space, mac_address: "m", details: { a: 1 })
      expect(log.reload).to have_attributes(event_type: "info", message: "hi", card_number: "C1", user_id: user.id, space_id: space.id, mac_address: "m")
      expect(log.details).to eq("a" => 1)
    end

    # log! swallows every failure (returns the logger result, never raises), so an invalid event type silently drops the log row
    it "reports validation errors and writes nothing" do
      expect(Rails.error).to receive(:report)
        .with(instance_of(ActiveRecord::RecordInvalid), hash_including(handled: true, context: hash_including(source: "tap_box_log.log!", event_type: "bogus")))
      expect { TapBoxLog.log!(event_type: "bogus", message: "x") }.not_to change(TapBoxLog, :count)
    end
  end

  describe "broadcast on create", mutant_expression: ["TapBoxLog*", "TapBoxLog.log!"] do
    it "prepends the rendered row to the tap_box_console stream" do
      expect { TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "streamed") }.to have_broadcasted_to("tap_box_console").from_channel(Turbo::StreamsChannel)
    end

    it "broadcasts on a stream named tap_box_console with target console-body" do
      TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "streamed row")
      payload = ActionCable.server.pubsub.broadcasts("tap_box_console").last
      expect(payload).to include("console-body").and include("streamed row").and include('action=\"prepend\"')
    end
  end

  describe "broadcast timing and failures", mutant_expression: ["TapBoxLog*", "TapBoxLog.log!"] do
    it "does not broadcast a row written in a transaction that rolls back" do
      expect do
        TapBoxLog.transaction do
          TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "undone")
          raise ActiveRecord::Rollback
        end
      end.not_to have_broadcasted_to("tap_box_console")
    end

    it "keeps the row and reports when the broadcast fails" do
      allow(Turbo::StreamsChannel).to receive(:broadcast_prepend_to).and_raise(StandardError, "cable down")
      expect(Rails.error).to receive(:report).with(instance_of(StandardError), hash_including(handled: true))
      expect { TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "kept") }.to change { TapBoxLog.where(message: "kept").count }.by(1)
    end

    it "does not broadcast the unregistered reader trace" do
      expect { TapBoxLog.log_unknown_reader(mac_address: "de:ad:be:ef:00:02") }.not_to have_broadcasted_to("tap_box_console")
    end
  end

  describe ".recent" do
    it "returns newest first, capped at 500" do
      old = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "old")
      old.update_columns(created_at: 1.day.ago)
      fresh = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "new")
      expect(TapBoxLog.recent.first).to eq(fresh)
      expect(TapBoxLog.recent.to_sql).to match(/LIMIT 500/)
    end
  end

  describe ".purge_old!" do
    it "deletes rows older than 30 days by default and keeps the rest" do
      stale = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "stale")
      stale.update_columns(created_at: 31.days.ago)
      keep = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "keep")
      mid = TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "mid")
      mid.update_columns(created_at: 10.days.ago)
      expect(TapBoxLog.purge_old!).to eq(1)
      expect(TapBoxLog.where(id: [stale.id, keep.id, mid.id]).pluck(:id)).to match_array([keep.id, mid.id])
      expect(TapBoxLog.purge_old!(days: 5)).to eq(1)
    end

    it "keeps a row that is exactly as old as the limit and deletes one a second older" do
      freeze_time do
        on_the_line = TapBoxLog.create!(event_type: TapBoxLog::INFO, message: "on the line", created_at: 30.days.ago)
        TapBoxLog.create!(event_type: TapBoxLog::INFO, message: "over", created_at: 30.days.ago - 1.second)
        expect(TapBoxLog.purge_old!).to eq(1)
        expect(TapBoxLog.pluck(:id)).to eq([on_the_line.id])
      end
    end
  end

  describe "named loggers" do
    let(:user) { create(:user, :regular_user) }
    let(:space) { create(:space) }

    it "log_card_tap records the raw tap with details" do
      row = TapBoxLog.log_card_tap(card_number: "C", mac_address: "m", space_id_param: "3")
      expect(row).to have_attributes(event_type: "card_tap", message: "Card tapped on reader")
      expect(row.details).to eq("rfid" => "C", "mac_address" => "m", "space_id_param" => "3")
    end

    it "log_sign_in and log_sign_out name the space" do
      expect(TapBoxLog.log_sign_in(user: user, card_number: "C", space: space, mac_address: "m").message).to eq("#{user.name} signed into #{space.name}")
      expect(TapBoxLog.log_sign_out(user: user, card_number: "C", space: space, mac_address: "m").message).to eq("#{user.name} signed out of #{space.name}")
    end

    it "log_sign_out with a previous space records a space switch" do
      prev = create(:space)
      row = TapBoxLog.log_sign_out(user: user, card_number: "C", space: space, mac_address: "m", previous_space: prev)
      expect(row.message).to eq("#{user.name} signed out of #{prev.name} (switching spaces)")
      expect(row.details).to eq("previous_space_id" => prev.id, "action" => "space_switch")
    end

    it "classifies the warning/error/info loggers" do
      expect(TapBoxLog.log_unlinked_card(card_number: "C", space: space, mac_address: "m").event_type).to eq("warning")
      expect(TapBoxLog.log_new_unknown_card(card_number: "C", space: space, mac_address: "m").event_type).to eq("warning")
      expect(TapBoxLog.log_invalid_rfid(card_number: nil, mac_address: "m", errors: ["bad"]).event_type).to eq("error")
      expect(TapBoxLog.log_no_space_resolved(card_number: "C", mac_address: "m").event_type).to eq("error")
      expect(TapBoxLog).not_to respond_to(:log_new_pi_reader) # readers do not self-register
      expect(TapBoxLog.log_membership_check_queued(user: user, card_number: "C", space: space, mac_address: "m").event_type).to eq("info")
      expect(TapBoxLog.log_card_recognized(user: user, card_number: "C", space: space, mac_address: "m", elapsed_ms: 1.5).details).to include("user_email" => user.email, "resolve_time_ms" => 1.5)
    end

    it "log_card_tap_job_failure keeps the exception class and trimmed backtrace" do
      err = begin; raise ArgumentError, "boom"; rescue => e; e; end
      row = TapBoxLog.log_card_tap_job_failure(user: user, card_number: "C", space: space, exception: err)
      expect(row.message).to eq("CardTapJob failed for #{user.name}: boom")
      expect(row.details).to include("reason" => "card_tap_job_failure", "exception_class" => "ArgumentError")
      expect(row.details["backtrace"].size).to be <= 5
    end

    it "stores the faculty and this-semester flag of a not-engineering row, never the enrolled courses" do
      row = TapBoxLog.log_not_engineering(
        user: user,
        api_details: { "faculty" => "Arts", "student_this_semester" => true, "courses_enrolled" => ["GNG1103"] }
      )
      expect(row.reload.details).to eq("reason" => "not_engineering", "student_this_semester" => true, "faculty" => "Arts")
    end

    it "keeps the student number and email on a no-usable-identifier row" do
      row = TapBoxLog.log_no_queryable_identifier(user: user)
      expect(row.reload.details).to include("student_id" => user.student_id, "email" => user.email)
    end

    it "membership-check loggers use the membership_check or warning/error types" do
      expect(TapBoxLog.log_not_engineering(user: user, api_details: { "faculty" => "Arts" }).event_type).to eq("membership_check")
      expect(TapBoxLog.log_membership_revocation(user: user, revoked_count: 1, revoked_ids: [1]).event_type).to eq("membership_check")
      expect(TapBoxLog.log_not_engineering(user: user, api_details: {}).message).to include("unknown")
      expect(TapBoxLog.log_no_queryable_identifier(user: user).event_type).to eq("warning")
      expect(TapBoxLog.log_name_mismatch(user: user).event_type).to eq("warning")
      expect(TapBoxLog.log_student_id_mismatch(user: user).event_type).to eq("warning")
      expect(TapBoxLog.log_slow_api(user: user, elapsed_ms: 5000).event_type).to eq("warning")
      expect(TapBoxLog.log_api_http_error(user: user, http_status: 500, elapsed_ms: 1, response: response_double("x" * 600)).details["response"]).to eq("body_size" => 600, "content_type" => "")
      expect(TapBoxLog.log_api_timeout(user: user, elapsed_ms: 1, exception: Timeout::Error.new).event_type).to eq("error")
      expect(TapBoxLog.log_api_bad_json(user: user, exception: StandardError.new("j")).event_type).to eq("error")
    end
  end

  describe ".uoeng_response_summary" do
    it "keeps the key names and only the allow-listed values of a JSON object" do
      body = { "sex" => "F", "faculty" => "GENIE", "student_this_semester" => true, "courses_enrolled" => ["GNG1103", 7, { "a" => 1 }] }.to_json
      summary = TapBoxLog.uoeng_response_summary(response_double(body, content_type: "application/json"))

      expect(summary).to eq(
        body_size: body.bytesize, content_type: "application/json", keys: %w[sex faculty student_this_semester courses_enrolled],
        values: { "faculty" => "GENIE", "student_this_semester" => true }
      )
    end

    it "cuts long values, key names and key lists" do
      body = ({ "faculty" => "G" * 300 }.merge((1..80).to_h { |i| ["k#{i}" * 30, i] })).to_json
      summary = TapBoxLog.uoeng_response_summary(response_double(body))

      expect(summary[:values]["faculty"].length).to eq(100)
      expect(summary[:keys].size).to eq(50)
      expect(summary[:keys].map(&:length).max).to eq(50)
    end

    it "keeps only size and content type of a body that is not a JSON object" do
      ["<html>Ann</html>", "[1]", "null", ""].each do |body|
        expect(TapBoxLog.uoeng_response_summary(response_double(body, content_type: "text/html"))).to eq(body_size: body.bytesize, content_type: "text/html")
      end
    end

    it "keeps an empty value or a false one as it is" do
      body = { "faculty" => nil, "student_this_semester" => false }.to_json
      summary = TapBoxLog.uoeng_response_summary(response_double(body))

      expect(summary[:values]).to eq("faculty" => nil, "student_this_semester" => false)
    end

    it "keeps only the kind of a value that is not text, true, false or empty" do
      body = { "faculty" => { "name" => "Ann" }, "student_this_semester" => 7 }.to_json
      summary = TapBoxLog.uoeng_response_summary(response_double(body))

      expect(summary[:values]).to eq("faculty" => "Hash", "student_this_semester" => "Integer")
    end

    it "cuts a long content type" do
      summary = TapBoxLog.uoeng_response_summary(response_double("x", content_type: "a" * 300))

      expect(summary[:content_type].length).to eq(100)
    end

    it "is nil without a response" do
      expect(TapBoxLog.uoeng_response_summary(nil)).to be_nil
    end
  end

  describe "what each logger stores" do
    let(:user) { create(:user, :regular_user, student_id: "300000001") }
    let(:space) { create(:space) }
    let(:mac) { "aa:bb:cc:dd:ee:ff" }

    def stored(row)
      row.reload.attributes.slice(*%w[event_type message card_number user_id space_id mac_address details])
    end

    # A stored row, as written for this user and space unless the fields say otherwise.
    def expected(event_type, message, details: nil, **fields)
      row = { card_number: "C1", user_id: user.id, space_id: space.id, mac_address: nil }.merge(fields)
      row.merge(event_type: event_type, message: message, details: details&.deep_stringify_keys).stringify_keys
    end

    # A row about a reader or a card, before anyone is known.
    def anonymous(event_type, message, **fields)
      expected(event_type, message, user_id: nil, mac_address: mac, **fields)
    end

    def raised(error, backtrace: nil)
      error.tap { |e| e.set_backtrace(backtrace) if backtrace }
    end

    it "keeps the card, the reader and the sent space for a raw tap" do
      expect(stored(TapBoxLog.log_card_tap(card_number: "C1", mac_address: mac, space_id_param: "3")))
        .to eq(anonymous("card_tap", "Card tapped on reader", space_id: nil,
                         details: { rfid: "C1", mac_address: mac, space_id_param: "3" }))
      expect(TapBoxLog.log_card_tap(card_number: "C1", mac_address: mac).details).to include("space_id_param" => nil)
    end

    it "says what to fix when a reader has no space" do
      expect(stored(TapBoxLog.log_no_space_resolved(card_number: "C1", mac_address: mac))).to eq(
        anonymous("error", "No space resolved — reader not linked to any space", space_id: nil,
                  details: { reason: "no_space", suggestion: "Link this Pi reader to a space in admin settings" })
      )
    end

    it "says what to do about an unlinked card, a new card and a refused card number" do
      expect(stored(TapBoxLog.log_unlinked_card(card_number: "C1", space: space, mac_address: mac))).to eq(
        anonymous("warning", "Card exists but is NOT linked to any user — box will not flash green",
                  details: { reason: "unlinked_card", suggestion: "Link this card to a user via the staff dashboard" })
      )
      expect(stored(TapBoxLog.log_new_unknown_card(card_number: "C1", space: space, mac_address: mac))).to eq(
        anonymous("warning", "Brand new unknown card — temporary RFID created, needs linking",
                  details: { reason: "new_unknown_card",
                             suggestion: "This could be a new student card, a replacement card, " \
                                         "or a mistyped student number" })
      )
      expect(stored(TapBoxLog.log_invalid_rfid(card_number: "C1", mac_address: mac, errors: ["bad"]))).to eq(
        anonymous("error", "Failed to create RFID record — validation error", space_id: nil,
                  details: { reason: "invalid_rfid", errors: ["bad"] })
      )
    end

    it "keeps who, which card, where and which reader for a tap of a linked card" do
      fields = { user: user, card_number: "C1", space: space, mac_address: mac }

      expect(stored(TapBoxLog.log_card_recognized(**fields, elapsed_ms: 1.5))).to eq(
        expected("info", "Card recognized → #{user.name} (ID: #{user.id})", mac_address: mac,
                 details: { user_email: user.email, user_username: user.username, resolve_time_ms: 1.5 })
      )
      expect(stored(TapBoxLog.log_sign_in(**fields)))
        .to eq(expected("sign_in", "#{user.name} signed into #{space.name}", mac_address: mac))
      expect(stored(TapBoxLog.log_sign_out(**fields)))
        .to eq(expected("sign_out", "#{user.name} signed out of #{space.name}", mac_address: mac))
      expect(stored(TapBoxLog.log_membership_check_queued(**fields)))
        .to eq(expected("info", "Queuing membership eligibility check for #{user.name}", mac_address: mac))
    end

    it "keeps the space left and the space entered for a switch" do
      left = create(:space)
      row = TapBoxLog.log_sign_out(user: user, card_number: "C1", space: space, mac_address: mac, previous_space: left)

      expect(stored(row)).to eq(
        expected("sign_out", "#{user.name} signed out of #{left.name} (switching spaces)", mac_address: mac,
                 details: { previous_space_id: left.id, action: "space_switch" })
      )
    end

    it "keeps a sign in or out row when the space is not known" do
      fields = { user: user, card_number: "C1", space: nil, mac_address: mac }

      expect(TapBoxLog.log_sign_in(**fields)).to have_attributes(persisted?: true, user_id: user.id, space_id: nil)
      expect(TapBoxLog.log_sign_out(**fields)).to have_attributes(persisted?: true, user_id: user.id, space_id: nil)
    end

    it "keeps the error class and the first five backtrace lines of a failed tap job" do
      error = raised(ArgumentError.new("boom"), backtrace: (1..8).map { |n| "line #{n}" })
      row = TapBoxLog.log_card_tap_job_failure(user: user, card_number: "C1", space: space, exception: error)

      expect(stored(row)).to eq(
        expected("error", "CardTapJob failed for #{user.name}: boom",
                 details: { reason: "card_tap_job_failure", exception_class: "ArgumentError",
                            backtrace: (1..5).map { |n| "line #{n}" } })
      )
      without = TapBoxLog.log_card_tap_job_failure(user: nil, card_number: "C1", space: space,
                                                   exception: RuntimeError.new("x"))
      expect(without).to have_attributes(persisted?: true, user_id: nil)
      expect(without.details).to include("backtrace" => nil)
    end

    it "keeps the card and space of each membership check finding" do
      fields = { user: user, card_number: "C1", space: space }

      expect(stored(TapBoxLog.log_no_queryable_identifier(**fields))).to eq(
        expected("warning", "Cannot query uOEng for #{user.name} — no student ID and no @uottawa.ca email",
                 details: { reason: "no_queryable_identifier", student_id: user.student_id, email: user.email,
                            suggestion: "Student may have mistyped their student number " \
                                        "or is using a non-uOttawa email" })
      )
      answer = { "faculty" => "Arts", "student_this_semester" => false }
      expect(stored(TapBoxLog.log_not_engineering(**fields, api_details: answer))).to eq(
        expected("membership_check", "#{user.name} is NOT engineering — faculty: Arts",
                 details: { reason: "not_engineering", student_this_semester: false, faculty: "Arts" })
      )
      expect(stored(TapBoxLog.log_membership_revocation(**fields, revoked_count: 2, revoked_ids: [4, 5]))).to eq(
        expected("membership_check", "Revoking 2 active faculty membership(s) for #{user.name}",
                 details: { reason: "no_longer_engineering", revoked_membership_ids: [4, 5] })
      )
    end

    it "names only the field that differs for a name or student number mismatch" do
      fields = { user: user, card_number: "C1", space: space }

      expect(stored(TapBoxLog.log_name_mismatch(**fields))).to eq(
        expected("warning", "Name mismatch: uOEng and the account differ in name",
                 details: { reason: "name_mismatch", differing_field: "name",
                            suggestion: "Student may have linked someone else's card, or changed their name" })
      )
      expect(stored(TapBoxLog.log_student_id_mismatch(**fields))).to eq(
        expected("warning", "Student ID mismatch: uOEng and the account differ in student number",
                 details: { reason: "student_id_mismatch", differing_field: "student number",
                            faculty_membership: "not granted",
                            suggestion: "No faculty membership was granted from this answer. " \
                                        "Check the student card against the account, " \
                                        "then correct the student number or the card link" })
      )
    end

    it "keeps the timing, status and failure of a slow or failed uOEng call" do
      fields = { user: user, card_number: "C1", space: space }
      response = response_double("oops", content_type: "text/plain")
      summary = { body_size: 4, content_type: "text/plain" }

      expect(stored(TapBoxLog.log_slow_api(**fields, elapsed_ms: 6000))).to eq(
        expected("warning", "uOEng API slow response: 6000ms for #{user.name}",
                 details: { reason: "slow_api_response", elapsed_ms: 6000,
                            suggestion: "Membership check runs async so sign-in was not affected, " \
                                        "but staff dashboard popup may have been delayed" })
      )
      expect(stored(TapBoxLog.log_api_http_error(**fields, http_status: 503, elapsed_ms: 7, response: response))).to eq(
        expected("error", "uOEng API returned HTTP 503 for #{user.name}",
                 details: { reason: "uoeng_http_error", http_status: 503, elapsed_ms: 7, response: summary })
      )
      expect(stored(TapBoxLog.log_api_timeout(**fields, elapsed_ms: 9, exception: Timeout::Error.new))).to eq(
        expected("error", "uOEng API timed out after 9ms for #{user.name}",
                 details: { reason: "uoeng_timeout", elapsed_ms: 9, exception_class: "Timeout::Error",
                            suggestion: "uOEng server may be down or overloaded" })
      )
      bad = JSON::ParserError.new("unexpected character in body")
      expect(stored(TapBoxLog.log_api_bad_json(**fields, exception: bad, response: response))).to eq(
        expected("error", "uOEng API returned unparseable response for #{user.name}",
                 details: { reason: "uoeng_bad_json", response: summary, exception_class: "JSON::ParserError",
                            error: "could not be read as JSON" })
      )
    end

    it "names an unexpected answer shape apart from unreadable JSON" do
      error = User::UoengConcern::UnexpectedShape.new("faculty")

      expect(TapBoxLog.log_api_bad_json(user: user, exception: error).details)
        .to include("error" => "unexpected answer shape", "response" => nil)
    end

    it "keeps an unexpected failure of the check, three backtrace lines of it, and writes it to the server log" do
      error = raised(ArgumentError.new("boom"), backtrace: %w[one two three four])
      allow(Rails.logger).to receive(:fatal)
      TapBoxLog.log_engineering_check_error(user: user, card_number: "C1", space: space, exception: error)

      expect(stored(TapBoxLog.order(:id).last)).to eq(
        expected("error", "Engineering check failed for #{user.name}: ArgumentError — boom",
                 details: { reason: "engineering_check_exception", exception_class: "ArgumentError",
                            exception_message: "boom",
                            backtrace: %w[one two three] })
      )
      expect(Rails.logger).to have_received(:fatal).with(error)
      TapBoxLog.log_engineering_check_error(user: user, exception: RuntimeError.new("no trace"))
      expect(TapBoxLog.order(:id).last.details).to include("backtrace" => nil)
    end

    it "takes the membership check findings without a card or a space" do
      error = RuntimeError.new("x")
      rows = [
        TapBoxLog.log_no_queryable_identifier(user: user),
        TapBoxLog.log_not_engineering(user: user, api_details: {}),
        TapBoxLog.log_membership_revocation(user: user, revoked_count: 1, revoked_ids: [1]),
        TapBoxLog.log_name_mismatch(user: user),
        TapBoxLog.log_student_id_mismatch(user: user),
        TapBoxLog.log_slow_api(user: user, elapsed_ms: 1),
        TapBoxLog.log_api_http_error(user: user, http_status: 500, elapsed_ms: 1),
        TapBoxLog.log_api_timeout(user: user, elapsed_ms: 1, exception: error),
        TapBoxLog.log_api_bad_json(user: user, exception: error)
      ]

      expect(rows.map { |row| [row.persisted?, row.card_number, row.space_id] }).to all(eq([true, nil, nil]))
    end
  end

  describe "the trace of an unregistered reader" do
    let(:mac) { "de:ad:be:ef:00:01" }

    around { |example| freeze_time { example.run } }

    def traces = TapBoxLog.where(message: TapBoxLog::UNKNOWN_READER_MESSAGE)

    it "holds the address, the reason and what to do" do
      TapBoxLog.log_unknown_reader(mac_address: mac)

      expect(traces.sole).to have_attributes(
        event_type: "warning", mac_address: mac, card_number: nil, user_id: nil, space_id: nil,
        details: { "reason" => "unknown_reader",
                   "suggestion" => "Register this reader in admin > spaces > Manage RFID Readers" }
      )
    end

    it "is written again for one address only after an hour" do
      TapBoxLog.log_unknown_reader(mac_address: mac)
      travel(1.hour)
      TapBoxLog.log_unknown_reader(mac_address: mac)
      expect(traces.count).to eq(1)
      travel(1.second)
      TapBoxLog.log_unknown_reader(mac_address: mac)
      expect(traces.count).to eq(2)
    end

    it "is not held back by another address or by other rows about the same address" do
      TapBoxLog.log_card_tap(card_number: "C1", mac_address: mac)
      TapBoxLog.log_unknown_reader(mac_address: "de:ad:be:ef:00:02")
      TapBoxLog.log_unknown_reader(mac_address: mac)

      expect(traces.pluck(:mac_address)).to contain_exactly("de:ad:be:ef:00:02", mac)
    end

    it "is not written for anything but a full address" do
      [nil, 12, ["de:ad:be:ef:00:01"], "", "ab12", "de:ad:be:ef:00:0g"].each do |bad|
        TapBoxLog.log_unknown_reader(mac_address: bad)
      end

      expect(TapBoxLog.count).to eq(0)
    end
  end

  describe ".unknown_readers_seen" do
    around { |example| freeze_time { example.run } }

    def seen(mac, ago, message: TapBoxLog::UNKNOWN_READER_MESSAGE)
      TapBoxLog.create!(event_type: TapBoxLog::WARNING, message: message, mac_address: mac, created_at: ago.ago)
    end

    before do
      seen("older", 3.days)
      seen("twice", 5.days)
      seen("twice", 1.day)
      seen("last-week", 7.days - 1.hour)
      seen("stale", 7.days + 1.hour)
      seen("other-warning", 1.hour, message: "Something else")
    end

    it "lists each address of the last 7 days once, with its latest sighting, newest first" do
      expect(TapBoxLog.unknown_readers_seen)
        .to eq([["twice", 1.day.ago], ["older", 3.days.ago], ["last-week", (7.days - 1.hour).ago]])
    end

    it "takes another period and a cap" do
      expect(TapBoxLog.unknown_readers_seen(since: 8.days.ago).map(&:first)).to eq(%w[twice older last-week stale])
      expect(TapBoxLog.unknown_readers_seen(limit: 1)).to eq([["twice", 1.day.ago]])
    end
  end

  describe "the row pushed to the console" do
    def pushed = ActiveSupport::JSON.decode(ActionCable.server.pubsub.broadcasts("tap_box_console").last)

    it "is put at the top of the console, marked as new" do
      TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "just now", card_number: "C9")

      expect(pushed).to include('action="prepend"', 'target="console-body"', "console-new-row", "just now", "C9")
    end

    it "is reported with its event type when it cannot be pushed" do
      allow(Turbo::StreamsChannel).to receive(:broadcast_prepend_to).and_raise(StandardError, "cable down")
      expect(Rails.error).to receive(:report).with(
        instance_of(StandardError),
        hash_including(context: hash_including(source: "tap_box_log.broadcast_log", event_type: "info"))
      )

      TapBoxLog.log!(event_type: TapBoxLog::INFO, message: "kept")
    end
  end
end
