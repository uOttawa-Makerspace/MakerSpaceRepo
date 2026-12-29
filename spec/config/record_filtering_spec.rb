# frozen_string_literal: true

require "rails_helper"

# Active Record copies the request log's list once, when it loads. A record that is inspected, and a value in a logged
# query, are filtered only when that copy was made after the list was set.
RSpec.describe "The filtered values of records" do
  # The columns of each model that are filtered.
  filtered_columns = {
    User => %w[password access_token student_id flag_message],
    ApiRefreshToken => %w[token_digest],
    Certification => %w[share_token demotion_reason],
    Space => %w[keycode],
    Key => %w[custom_keycode additional_info],
    KeyRequest => %w[student_number phone_number emergency_contact emergency_contact_relation
                     emergency_contact_phone_number question_1 question_14],
    Rfid => %w[card_number],
    TapBoxLog => %w[card_number details],
    AdminChange => %w[details],
    CouponCode => %w[code],
    DesignDay => %w[sheet_key],
    GoogleCalendarChannel => %w[sync_token],
    StaffExternalUnavailability => %w[ics_url],
    StaffNeededCalendar => %w[calendar_url],
    Repository => %w[password],
    UoengProfile => %w[emplid],
    WalkInSafetySheet => %w[participant_signature guardian_signature minor_participant_name supervisor_names
                            supervisor_contacts emergency_contact_name emergency_contact_telephone
                            participant_telephone_at_home guardian_telephone_at_home guardian_telephone_at_work],
    JobOrder => %w[comments staff_comments user_comments],
    OrderItem => %w[admin_comments user_comments],
    Locker => %w[notes],
    LockerRental => %w[notes staff_notes],
    LockerPayment => %w[resolution_note],
    Shift => %w[reason],
    UserBookingApproval => %w[reason comments],
    ProcessedOrder => %w[payload],
    LearningModuleTrack => %w[scorm_state]
  }.freeze

  # What finds a fault stays readable.
  kept_columns = {
    User => %w[id username name email],
    TapBoxLog => %w[id mac_address message user_id],
    LockerPayment => %w[id hold_reason shopify_order_id],
    RecordedError => %w[reference message path]
  }.freeze

  def value_for(model, column)
    model.columns_hash.fetch(column).type.in?(%i[json jsonb]) ? { "text" => "Marker4821" } : "Marker4821"
  end

  def request_filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

  it "filters the same column names in Active Record as in the request log" do
    connection = ActiveRecord::Base.connection
    names = connection.tables.flat_map { |table| connection.columns(table).map(&:name) }.uniq
    filtered = lambda do |filter|
      names.reject { |name| filter.filter_param(name, "text") == "text" }
    end

    expect(filtered.call(ActiveRecord::Base.inspection_filter)).to eq(filtered.call(request_filter))
  end

  filtered_columns.each do |model, columns|
    it "leaves the filtered columns out of an inspected #{model.name}" do
      record = model.new
      columns.each { |column| record[column] = value_for(model, column) }

      text = record.inspect

      expect(columns.reject { |column| text.include?("#{column}: [FILTERED]") }).to be_empty
      expect(text).not_to include("Marker4821")
    end
  end

  kept_columns.each do |model, columns|
    it "keeps what finds a fault in an inspected #{model.name}" do
      record = model.new
      values = columns.index_with { |column| model.columns_hash.fetch(column).type == :integer ? 4821 : "Kept4821" }
      values.each { |column, value| record[column] = value }

      expect(columns.select { |column| record.attribute_for_inspect(column).include?("FILTERED") }).to be_empty
    end
  end

  it "leaves the filtered values of a saved record out" do
    user = create(:user, :regular_user, flag_message: "; Marker4821", student_id: "Marker4822")
    calendar = StaffExternalUnavailability.new(user: user, ics_url: "https://cal.test/Marker4823.ics")

    expect(user.reload.inspect).not_to include("Marker482", user.password)
    expect(user.inspect).to include(user.username)
    expect(calendar.inspect).not_to include("Marker482")
  end

  it "leaves them out of the values of a logged query" do
    logged = StringIO.new
    original = ActiveRecord::Base.logger
    begin
      ActiveRecord::Base.logger = ActiveSupport::Logger.new(logged, level: :debug)
      User.where(flag_message: "Marker4821", username: "kept4821").to_a
      StaffNeededCalendar.where(calendar_url: "Marker4822").to_a
      Rfid.where(card_number: "Marker4823").to_a
    ensure
      ActiveRecord::Base.logger = original
    end

    expect(logged.string).to include("[FILTERED]", "kept4821")
    expect(logged.string).not_to include("Marker482")
  end
end
