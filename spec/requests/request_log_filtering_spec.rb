# frozen_string_literal: true

require "rails_helper"

# The page to go back to (back_to, return_to) is a whole address and can hold a link's token in its query, so the
# request log shows neither: not in the parameters line, the redirect line or the request line. The old address of
# the rewards page, which claim links in earlier mails use, does not show their token either. Nor does it show the
# code of a space or of a key, or the addresses of linked calendars.
RSpec.describe "The request log", type: :request do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }
  let(:token) { "SecretToken123" }
  let(:link_page) { "/rewards/link_cc_to_user?token=#{token}" }
  let(:logged) { StringIO.new }

  around do |example|
    originals = [Rails.logger, ActionController::Base.logger, ActiveSupport::LogSubscriber.logger]
    begin
      Rails.logger = ActionController::Base.logger =
        ActiveSupport::LogSubscriber.logger = ActiveSupport::Logger.new(logged, level: :info)
      example.run
    ensure
      Rails.logger, ActionController::Base.logger, ActiveSupport::LogSubscriber.logger = originals
    end
  end

  def log_lines(start) = logged.string.lines.map(&:strip).select { |line| line.include?(start) }

  it "leaves the token out of the answer to an old claim link" do
    get "/cc_moneys/link_cc_to_user?token=#{token}"

    expect(response).to redirect_to(link_page)
    expect(log_lines('Started GET "/cc_moneys')).to contain_exactly(a_string_including("token=[FILTERED]"))
    expect(logged.string).not_to include(token)
  end

  it "leaves the address out of the redirect to the sign-in page and of the request for that page" do
    get link_page
    expect(response).to redirect_to(login_path(back_to: link_page))

    get response.location

    expect(log_lines("Redirected to")).to eq(["Redirected to http://www.example.com/login?back_to=[FILTERED]"])
    expect(log_lines('Started GET "/login')).to contain_exactly(a_string_including("/login?back_to=[FILTERED]"))
    expect(logged.string).not_to include(token)
  end

  it "leaves it out of the sign-in form's parameters, and signs in to the page it named" do
    post login_authentication_path,
         params: { username_email: user.username, password: password, back_to: link_page }

    expect(response).to redirect_to(link_page)
    expect(log_lines("Parameters:")).to contain_exactly(a_string_including('"back_to" => "[FILTERED]"'))
    expect(log_lines("Redirected to"))
      .to eq(["Redirected to http://www.example.com/rewards/link_cc_to_user?token=[FILTERED]"])
    expect(logged.string).not_to include(token)
  end

  it "leaves it out of the language switch's parameters, and returns to the page it named" do
    patch locale_path, params: { locale: "fr", return_to: link_page }

    expect(response).to redirect_to(link_page)
    expect(log_lines("Parameters:")).to contain_exactly(a_string_including('"return_to" => "[FILTERED]"'))
    expect(logged.string).not_to include(token)
  end

  it "leaves out the code of a space and of a key" do
    space = create(:space)
    post login_authentication_path, params: { username_email: create(:user, :admin).username, password: password }
    logged.truncate(0)

    patch update_keycode_admin_spaces_path, params: { space_id: space.id, keycode: "Code4821" }
    post admin_spaces_path, params: { space_params: { name: "Print room", keycode: "Code4822" } }
    post admin_keys_path,
         params: { key: { number: 5, key_type: "keycard", status: "inventory", custom_keycode: "Code4823" } }

    expect([space.reload.keycode, Space.find_by!(name: "Print room").keycode, Key.last.custom_keycode])
      .to eq(%w[Code4821 Code4822 Code4823])
    expect(log_lines("Parameters:")).to match(
      [
        a_string_including('"keycode" => "[FILTERED]"'),
        a_string_including('"keycode" => "[FILTERED]"'),
        a_string_including('"custom_keycode" => "[FILTERED]"')
      ]
    )
    expect(logged.string).not_to include("Code482")
  end

  it "leaves out the addresses of linked calendars, and keeps the fields sent beside them" do
    space = create(:space)
    post login_authentication_path, params: { username_email: create(:user, :admin).username, password: password }
    logged.truncate(0)

    patch update_external_unavailabilities_staff_unavailabilities_path,
          params: { external_calendar: ["https://cal.example/private/Address4821.ics"] }
    put update_staff_needed_calendars_admin_spaces_path,
        params: { space_id: space.id, staff_needed_calendar: ["https://cal.example/private/Address4822.ics"],
                  staff_needed_calendar_name: ["Hours"] }

    expect(log_lines("Parameters:")).to match(
      [
        a_string_including('"external_calendar" => "[FILTERED]"'),
        a_string_including('"staff_needed_calendar" => "[FILTERED]"', '"staff_needed_calendar_name" => ["Hours"]')
      ]
    )
    get root_path, params: { external_calendar: ["https://cal.example/private/Address4823.ics"] }
    expect(logged.string).not_to include("Address482")
  end

  it "leaves out what a learning module reports about a learner" do
    learning_module = create(:learning_module, :with_scorm_object, training: create(:training))
    learning_module.update_columns(scorm_status: LearningModule.scorm_statuses[:ready], scorm_prefix: "scorm/x")
    post login_authentication_path, params: { username_email: user.username, password: password }
    logged.truncate(0)

    post scorm_commit_learning_area_path(learning_module.id),
         params: { "cmi.suspend_data" => "Text4821", "cmi.comments_from_learner" => "Text4822" }, as: :json

    expect(response).to have_http_status(:ok)
    expect(log_lines("Parameters:")).to contain_exactly(
      a_string_including('"cmi.suspend_data" => "[FILTERED]"', '"cmi.comments_from_learner" => "[FILTERED]"')
    )
    expect(logged.string).not_to include("Text482")
  end

  it "leaves the buyer out of an order webhook, and keeps the order's own fields",
     mutant_expression: "CustomWebhooksController#process_action" do
    address = { name: "Buyer4821", address1: "Buyer4822" }
    signed_orders_paid(
      { id: 9001, name: "#1042", email: "Buyer4823@example.com", phone: "Buyer4824",
        contact_email: "Buyer4825@example.com",
        browser_ip: "Buyer4826", note: "Buyer4827", note_attributes: [{ name: "n", value: "Buyer4828" }],
        customer: { email: "Buyer4829@example.com" }, billing_address: address, shipping_address: address,
        client_details: { user_agent: "Buyer4830" }, payment_details: { credit_card_number: "Buyer4831" },
        order_status_url: "https://shop.test/Buyer4832", fulfillments: [{ email: "Buyer4833@example.com" }],
        landing_site: "/invoices/Buyer4834", refunds: [{ transactions: [{ receipt: { payer: "Buyer4835" } }] }] }
    )

    expect(response).to have_http_status(:ok)
    expect(logged.string).not_to include("Buyer48")
    expect(log_lines("Parameters:")).to contain_exactly(a_string_including('"name" => "#1042"', '"id" => 9001'))
  end

  it "keeps an e-mail address sent by any other page" do
    get root_path, params: { email: "member@example.com" }

    expect(log_lines("Parameters:")).to contain_exactly(a_string_including('"email" => "member@example.com"'))
  end

  it "leaves out the card number of a tap" do
    post "/rfid/card_number", params: { rfid: "Card4821", mac_address: "aa:bb:cc:dd:ee:ff" }, as: :json

    expect(log_lines("Parameters:")).to contain_exactly(a_string_including('"rfid" => "[FILTERED]"'))
    expect(logged.string).not_to include("Card4821")
  end

  it "leaves out the text of a flag, added or removed" do
    member = create(:user, :regular_user)
    post login_authentication_path, params: { username_email: create(:user, :admin).username, password: password }
    logged.truncate(0)

    post flag_users_path, params: { flagged_user: member.id, flag_message: "Text4821" }
    put remove_flag_users_path(repo_user_id: member.id), params: { flag_msg: "Text4821" }

    expect(member.reload.flag_message).to be_blank
    expect(log_lines("Parameters:")).to match(
      [
        a_string_including('"flag_message" => "[FILTERED]"'),
        a_string_including('"flag_msg" => "[FILTERED]"')
      ]
    )
    expect(logged.string).not_to include("Text4821")
  end
end
