# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Airbrake blocklist" do
  let(:keys) { Rails.application.config.x.airbrake_blocklist_keys }

  %w[password refresh_token access_token Authorization X-Refresh-Token HTTP_AUTHORIZATION token X-Shopify-Hmac-Sha256 HTTP_X_SHOPIFY_HMAC_SHA256 back_to return_to referer HTTP_REFERER HTTP_COOKIE keycode custom_keycode external_calendar staff_needed_calendar external_calendar[] staff_needed_calendar%5B%5D flag_msg flag_message].each do |name|
    it "filters #{name}" do
      expect(keys.any? { |re| re.match?(name) }).to be(true)
    end
  end

  it "does not filter ordinary params" do
    %w[username staff_needed_calendar_name staff_needed_calendar_color staff_needed_calendar_role].each do |name|
      expect(keys.any? { |re| re.match?(name) }).to be(false), name
    end
  end

  it "filters the referring page out of a notice's headers and context" do
    notice = Airbrake::Notice.new(RuntimeError.new("boom"))
    notice[:context][:headers] = { "HTTP_REFERER" => "https://example.test/page", "HTTP_ACCEPT" => "text/html" }
    notice[:context][:referer] = "https://example.test/page"

    Airbrake::Filters::KeysBlocklist.new(keys).call(notice)

    expect(notice[:context][:headers]).to eq("HTTP_REFERER" => "[Filtered]", "HTTP_ACCEPT" => "text/html")
    expect(notice[:context][:referer]).to eq("[Filtered]")
  end

  it "filters the cookies out of a notice's request headers" do
    notice = Airbrake::Notice.new(RuntimeError.new("boom"))
    notice[:context][:headers] = { "HTTP_COOKIE" => "_session=abc", "HTTP_ACCEPT" => "text/html" }

    Airbrake::Filters::KeysBlocklist.new(keys).call(notice)

    expect(notice[:context][:headers]).to eq("HTTP_COOKIE" => "[Filtered]", "HTTP_ACCEPT" => "text/html")
  end

  it "filters the Shopify webhook signature header out of a notice's request headers" do
    notice = Airbrake::Notice.new(RuntimeError.new("boom"))
    notice[:context][:headers] = {
      "HTTP_X_SHOPIFY_HMAC_SHA256" => "c2lnbmF0dXJl",
      "HTTP_X_SHOPIFY_TOPIC" => "orders/paid"
    }

    Airbrake::Filters::KeysBlocklist.new(keys).call(notice)

    expect(notice[:context][:headers]).to eq(
      "HTTP_X_SHOPIFY_HMAC_SHA256" => "[Filtered]",
      "HTTP_X_SHOPIFY_TOPIC" => "orders/paid"
    )
  end

  it "filters every name the request log filters" do
    connection = ActiveRecord::Base.connection
    names = connection.tables.flat_map { |table| connection.columns(table).map(&:name) }.uniq
    names += %w[rfid code customer billing_address cmi.suspend_data external_calendar[] flag_msg]
    request_log = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    logged = names.reject { |name| request_log.filter_param(name, "text") == "text" }

    expect(logged.size).to be > 50
    expect(logged.reject { |name| keys.any? { |pattern| pattern.match?(name) } }).to be_empty
  end

  it "leaves a report what finds the fault" do
    error = RuntimeError.new("boom")
    params = { request_id: "request-1", reference: "3f2a9c1e", controller: "job_orders", action: "show",
               job_order_id: 5, locker_payment_id: 6, hold_reason: "amount", refusal: :deadlock, summary: "failed",
               email: "Text4826", card_number: "Text4821", flag_message: "Text4822", customer: { email: "Text4823" },
               items: [{ comments: "Text4824" }] }
    notice = Airbrake::Notice.new(error, params.deep_dup)
    notice[:context].merge!(request_id: "request-1", reference: "3f2a9c1e", component: "job_orders", action: "show",
                            user: { id: 7, username: "member", email: "Text4827" },
                            url: "https://example.test/a?id=5&card_number=Text4825")

    Airbrake::Filters::KeysBlocklist.new(keys).call(notice)

    expect(notice[:params]).to eq(params.merge(email: "[Filtered]", card_number: "[Filtered]",
                                               flag_message: "[Filtered]", customer: "[Filtered]",
                                               items: [{ comments: "[Filtered]" }]))
    expect(notice[:context]).to include(
      request_id: "request-1", reference: "3f2a9c1e", component: "job_orders", action: "show",
      user: { id: 7, username: "member", email: "[Filtered]" },
      url: "https://example.test/a?id=5&card_number=[Filtered]",
      error_message: "boom"
    )
    expect(notice[:errors].first).to include(type: "RuntimeError", message: "boom")
  end
end
