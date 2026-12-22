# frozen_string_literal: true

require "rails_helper"

# The mails that carry a personal link (password reset, account unlock, email confirmation, change of email and the
# CC Money claim), queued by the action that asks for them and delivered later: who gets each one, that its link
# works, that the link lasts from the request and not from the delivery, and when nothing is sent.
RSpec.describe "Mails with a personal link", type: :request do
  include ActiveSupport::Testing::TimeHelpers
  include ShopOrderApplierSpecHelpers

  let(:password) { "asa32A353#" }
  let(:requested_at) { Time.zone.parse("2026-11-10 12:00") }
  let(:user) { create(:user, :regular_user) }

  before do
    block_external_http!
    ActionMailer::Base.deliveries.clear
  end

  def sign_in_as(account)
    post login_authentication_path, params: { username_email: account.username, password: password }
  end

  # Delivers what is queued, that long after the request.
  def deliver(after: 1.minute)
    travel_to(requested_at + after) { perform_enqueued_jobs }
    ActionMailer::Base.deliveries
  end

  def request_at_start(&) = travel_to(requested_at, &)

  def body_text(mail) = mail.multipart? ? mail.parts.map { |part| part.body.decoded }.join : mail.body.decoded

  def token_in(mail) = CGI.unescape(body_text(mail)[/token=([^"'&\s<]+)/, 1])

  # Whether the resolver still accepts the token that long after the request.
  def works_at?(age, token)
    travel_to(requested_at + age) { yield(token).present? }
  end

  def expect_mail(mail, to:, subject:) = expect([mail.to, mail.subject]).to(eq([[to], subject]))

  def expect_lifetime(lifetime, token, &)
    expect(works_at?(lifetime - 1.minute, token, &)).to be(true)
    expect(works_at?(lifetime + 1.second, token, &)).to be(false)
  end

  def expect_page_after(age, path)
    travel_to(requested_at + age) { get path }
    expect(response).to have_http_status(:ok)
  end

  describe "password reset" do
    def ask_reset(account = user) = patch(reset_password_path, params: { email: account.email })
    def resolve = ->(token) { User.find_by_token_for(:password_reset, token) }

    before { request_at_start { ask_reset } }

    it "goes to the account with a link that lasts 2 hours from the request" do
      mail = deliver(after: 1.hour).sole

      expect([mail.to, mail.subject]).to eq([[user.email], "Reset your MakerRepo password"])
      expect(works_at?(119.minutes, token_in(mail), &resolve)).to be(true)
      expect(works_at?(2.hours + 1.second, token_in(mail), &resolve)).to be(false)
      travel_to(requested_at + 90.minutes) { get reset_password_form_users_path(token: token_in(mail)) }
      expect(response).to have_http_status(:ok)
    end

    it "sends two working links for two requests" do
      request_at_start { ask_reset }

      mails = deliver

      expect(mails.map(&:to)).to eq([[user.email], [user.email]])
      expect(mails.map { |mail| works_at?(1.hour, token_in(mail), &resolve) }).to eq([true, true])
    end

    it "is not sent once its 2 hours are over" do
      expect(deliver(after: 2.hours + 1.second)).to be_empty
    end

    it "is not sent once the password has changed" do
      user.reload.store_new_password!("Brand-new-pw-7731!")

      expect(deliver).to be_empty
    end

    it "is not sent to a deleted account" do
      user.reload.soft_delete!

      expect(deliver).to be_empty
    end

    it "is not sent once the account's address has changed" do
      user.update_columns(email: "moved@example.test")

      expect(deliver).to be_empty
    end

    it "is sent to the address it was asked for when only the case of the stored address has changed" do
      asked_for = user.email
      user.update_columns(email: asked_for.upcase)

      mail = deliver.sole

      expect(mail.to).to eq([asked_for])
      expect(works_at?(1.hour, token_in(mail), &resolve)).to be(true)
    end

    it "is still sent when an admin locks or deactivates the account meanwhile" do
      user.reload.admin_lock!
      user.deactivate!

      expect(works_at?(1.hour, token_in(deliver.sole), &resolve)).to be(true)
    end
  end

  describe "a password reset link already mailed" do
    let(:new_password) { "Brand-new-pw-7731!" }
    let!(:token) { user.generate_token_for(:password_reset) }

    def reset_with(token)
      patch reset_password_confirmation_users_path,
            params: { token: token, password: new_password, password_confirmation: new_password }
    end

    def expect_link_refused
      get reset_password_form_users_path(token: token)
      expect(response).to redirect_to(forgot_password_path)
      expect { reset_with(token) }.not_to(change { user.reload.password })
    end

    it "shows neither the address nor the password hash to whoever reads it" do
      contents = Base64.decode64(token.split("--").first)
      hash_parts = user.password.to_s.chars.each_cons(8).map(&:join)

      expect(contents).to include(user.id.to_s)
      expect(contents.downcase).not_to include(user.email.downcase)
      expect(hash_parts.select { |part| contents.include?(part) }).to eq([])
    end

    it "stops working once the account's address changes" do
      sign_in_as(user)
      post confirm_edited_email_users_path, params: { token: user.generate_email_change_token("new@example.test") }
      expect(user.reload.email).to eq("new@example.test")
      delete perform_logout_path

      expect_link_refused
    end

    it "keeps working when only the case of the stored address changes" do
      user.update_columns(email: user.email.upcase)

      reset_with(token)

      expect(user.reload.pword).to eq(new_password)
    end

    it "keeps working after a sign-in that leaves the password hash as it is" do
      sign_in_as(user)
      delete perform_logout_path

      reset_with(token)

      expect(user.reload.pword).to eq(new_password)
    end

    context "when the sign-in hashes the password again" do
      around do |example|
        original = BCrypt::Engine.cost
        example.run
      ensure
        BCrypt::Engine.cost = original
      end

      before { BCrypt::Engine.cost += 1 }

      it "stops working" do
        expect { sign_in_as(user) }.to(change { user.reload.password })
        delete perform_logout_path

        expect_link_refused
      end
    end
  end

  describe "account unlock" do
    def resolve = ->(token) { User.find_by_token_for(:account_unlock, token) }

    before { request_at_start { user.lock_account! } }

    it "goes to the account with a link that lasts 1 hour from the lock" do
      mail = deliver(after: 30.minutes).sole

      expect([mail.to, mail.subject]).to eq([[user.email], "Unlock your MakerRepo Account"])
      expect(works_at?(59.minutes, token_in(mail), &resolve)).to be(true)
      expect(works_at?(1.hour + 1.second, token_in(mail), &resolve)).to be(false)
      travel_to(requested_at + 45.minutes) { get unlock_account_users_path(token: token_in(mail)) }
      expect(response).to have_http_status(:ok)
    end

    it "is not sent once its hour is over" do
      expect(deliver(after: 1.hour + 1.second)).to be_empty
    end

    it "is not sent once the account is unlocked" do
      user.reload.admin_unlock!

      expect(deliver).to be_empty
    end

    it "sends only the link of the newest lock after an unlock and a new lock" do
      travel_to(requested_at + 10.seconds) do
        user.reload.admin_unlock!
        user.lock_account!
      end

      expect(works_at?(30.minutes, token_in(deliver.sole), &resolve)).to be(true)
    end

    it "is not sent to a deleted account" do
      user.reload.soft_delete!

      expect(deliver).to be_empty
    end

    it "goes to the account's address at delivery" do
      user.update_columns(email: "moved@example.test")

      expect(deliver.sole.to).to eq(["moved@example.test"])
    end
  end

  describe "email confirmation" do
    let(:user) { create(:user, :regular_user_not_confirmed) }

    def resolve = ->(token) { User.find_by_token_for(:email_confirmation, token) }

    def expect_confirmation(mail, to:)
      expect_mail(mail, to: to, subject: "Makerepo | Please confirm your email")
      expect_lifetime(3.days, token_in(mail), &resolve)
      expect_page_after(1.day, confirm_users_path(token: token_in(mail)))
    end

    it "is sent at sign-up with a link that lasts 3 days" do
      attributes = FactoryBot.attributes_for(:user, :regular_user, password: password, name: "Pat Member")
      request_at_start { post users_path, params: { user: attributes } }

      expect_confirmation(deliver(after: 1.hour).sole, to: attributes[:email].downcase)
    end

    it "is sent again on request" do
      request_at_start { post resend_confirmation_users_path, params: { user: { email: user.email } } }

      expect_confirmation(deliver(after: 1.hour).sole, to: user.email)
    end

    it "goes to the account's address at delivery, also for a locked account" do
      request_at_start { post resend_confirmation_users_path, params: { user: { email: user.email } } }
      user.update_columns(email: "moved@example.test", locked: true)

      expect_confirmation(deliver.sole, to: "moved@example.test")
    end
  end

  describe "change of email" do
    def resolve = ->(token) { User.email_change_from_token(token) }

    def ask_change(address)
      post change_email_users_path,
           params: { new_email: address, confirm_new_email: address, current_password: password }
    end

    before do
      request_at_start do
        sign_in_as(user)
        ask_change("new@example.test")
      end
    end

    it "goes to the new address with a link that lasts 24 hours from the request" do
      mail = deliver(after: 1.hour).sole

      expect([mail.to, mail.subject]).to eq([["new@example.test"], "Makerepo | Please confirm your new email"])
      expect(works_at?(24.hours - 1.minute, token_in(mail), &resolve)).to be(true)
      expect(works_at?(24.hours + 1.second, token_in(mail), &resolve)).to be(false)
    end

    it "sends a working link to each address asked for" do
      request_at_start { ask_change("other@example.test") }

      mails = deliver

      expect(mails.map(&:to)).to eq([["new@example.test"], ["other@example.test"]])
      travel_to(requested_at + 1.hour) do
        expect(mails.map { |mail| User.email_change_from_token(token_in(mail)) })
          .to eq([[user, "new@example.test"], [user, "other@example.test"]])
      end
    end
  end

  describe "change of email asked by an admin" do
    let(:admin) { create(:user, :admin) }

    it "goes to the new address at once with a link that lasts 24 hours" do
      request_at_start do
        sign_in_as(admin)
        patch change_email_admin_user_path(user),
              params: { new_email: "new@example.test", confirm_new_email: "new@example.test" }
      end

      mail = ActionMailer::Base.deliveries.sole

      expect_mail(mail, to: "new@example.test", subject: "Makerepo | Please confirm your new email")
      expect_lifetime(24.hours, token_in(mail)) { |token| User.email_change_from_token(token) }
    end
  end

  describe "CC Money claim" do
    let(:admin) { create(:user, :admin) }
    let(:row) { create(:cc_money, user: nil, linked: false, cc: 30, purchaser_email: "buyer@example.test") }

    def resolve = ->(token) { CcMoney.for_claim_token(token) }

    def expect_claim_of(row, token)
      travel_to(requested_at + 1.day) { expect(CcMoney.for_claim_token(token)).to eq(row) }
    end

    def expect_claim(mail, to:, row:)
      expect_mail(mail, to: to, subject: "Your CEED Credits (CC) order")
      expect(body_text(mail)).to include("<b>30 CCs</b>")
      expect_lifetime(30.days, token_in(mail), &resolve)
      expect_claim_of(row, token_in(mail))
    end

    it "is sent for a paid order of a buyer without an account" do
      request_at_start do
        apply_order({ id: 7201, customer: { email: "buyer@example.test" },
                      line_items: [{ product_id: Payments::ShopifyAdapter::Order::CC_PRODUCT_ID, quantity: 3 }] })
      end

      expect_claim(deliver(after: 1.hour).sole, to: "buyer@example.test", row: CcMoney.order(:id).last)
    end

    it "is sent again by an admin" do
      request_at_start do
        sign_in_as(admin)
        post admin_cc_money_claim_email_path(row), params: { email: "buyer@example.test" }
      end

      expect_claim(deliver(after: 1.hour).sole, to: "buyer@example.test", row: row)
    end

    it "is sent to the corrected purchase address" do
      request_at_start do
        sign_in_as(admin)
        patch admin_cc_money_purchase_email_path(row), params: { email: "right@example.test" }
      end

      expect_claim(deliver(after: 1.hour).sole, to: "right@example.test", row: row)
    end
  end

  describe "a link that no longer applies when the mail is built" do
    let(:logged) { StringIO.new }

    around do |example|
      original = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(logged)
      example.run
    ensure
      Rails.logger = original
    end

    def expect_nothing_sent(mail_name, record, after: 1.minute)
      expect(deliver(after:)).to be_empty
      expect(logged.string).to include("MsrMailer##{mail_name} not sent: its link no longer applies (#{record})")
    end

    context "with an email confirmation" do
      let(:user) { create(:user, :regular_user_not_confirmed) }

      before { request_at_start { post resend_confirmation_users_path, params: { user: { email: user.email } } } }

      it "is not sent once the address is confirmed" do
        user.reload.confirm_email!

        expect_nothing_sent("confirmation_email", "user #{user.id}")
      end

      it "is not sent to a deleted account" do
        user.reload.soft_delete!

        expect_nothing_sent("confirmation_email", "user #{user.id}")
      end

      it "is not sent once its 3 days are over" do
        expect_nothing_sent("confirmation_email", "user #{user.id}", after: 3.days + 1.second)
      end
    end

    context "with a change of email" do
      before do
        request_at_start do
          sign_in_as(user)
          post change_email_users_path,
               params: { new_email: "new@example.test", confirm_new_email: "new@example.test",
                         current_password: password }
        end
      end

      def expect_change_not_sent(**) = expect_nothing_sent("email_confirmation_email", "user #{user.id}", **)

      it "is not sent once the password has changed" do
        user.reload.store_new_password!("Brand-new-pw-7731!")

        expect_change_not_sent
      end

      it "is not sent once the account's address has changed" do
        user.update_columns(email: "moved@example.test")

        expect_change_not_sent
      end

      it "is not sent once the account is deleted" do
        user.reload.soft_delete!

        expect_change_not_sent
      end

      it "is not sent once its 24 hours are over" do
        expect_change_not_sent(after: 24.hours + 1.second)
      end
    end

    context "with a CC Money claim" do
      let(:admin) { create(:user, :admin) }
      let(:row) { create(:cc_money, user: nil, linked: false, cc: 30, purchaser_email: "buyer@example.test") }

      before do
        request_at_start do
          sign_in_as(admin)
          post admin_cc_money_claim_email_path(row), params: { email: "buyer@example.test" }
        end
      end

      it "is not sent once the purchase is claimed" do
        row.reload.link_to(create(:user, :regular_user, email: "buyer@example.test"))

        expect_nothing_sent("send_cc_money_email", "cc_money #{row.id}")
      end

      it "sends only the newest link after it is sent again" do
        request_at_start { post admin_cc_money_claim_email_path(row), params: { email: "buyer@example.test" } }

        mail = deliver.sole

        travel_to(requested_at + 1.hour) { expect(CcMoney.for_claim_token(token_in(mail))).to eq(row) }
      end

      it "goes only to the corrected address once the purchase address is corrected" do
        request_at_start do
          patch admin_cc_money_purchase_email_path(row), params: { email: "right@example.test" }
        end

        expect(deliver.map(&:to)).to eq([["right@example.test"]])
      end

      it "is not sent once its 30 days are over" do
        expect_nothing_sent("send_cc_money_email", "cc_money #{row.id}", after: 30.days + 1.second)
      end
    end
  end

  # A mail queued by the previous release holds the token itself as its last argument.
  describe "a mail queued with a ready token", :queues_ready_token do
    def queue(mail, *args) = ApplicationMailDeliveryJob.perform_later("MsrMailer", mail, "deliver_now", args: args)

    def delivered_token
      perform_enqueued_jobs
      token_in(ActionMailer::Base.deliveries.sole)
    end

    # What the previous release's reset token held: the account and the end of its password hash.
    def previous_reset_token(account)
      definition = User.token_definitions.fetch(:password_reset)
      definition.message_verifier.generate(
        [account.id, account.password.to_s.last(10)], purpose: definition.full_purpose, expires_in: 2.hours
      )
    end

    it "does not send a password reset whose token was made by the previous release" do
      allow(Rails.logger).to receive(:info).and_call_original
      queue("forgot_password", user.email, previous_reset_token(user))
      perform_enqueued_jobs

      expect(ActionMailer::Base.deliveries).to be_empty
      expect(Rails.logger).to have_received(:info)
        .with("MsrMailer#forgot_password not sent: its link no longer applies (user #{user.id})")
    end

    it "delivers an account unlock" do
      user.update_columns(locked: true, locked_until: 1.hour.from_now)
      token = user.generate_token_for(:account_unlock)
      queue("unlock_account", user, token)

      expect(delivered_token).to eq(token)
    end

    it "delivers an email confirmation" do
      queue("confirmation_email", user, "TOKEN123")

      expect(delivered_token).to eq("TOKEN123")
    end

    it "delivers a change of email" do
      queue("email_confirmation_email", "new@example.test", user, "TOKEN123")

      expect(delivered_token).to eq("TOKEN123")
      expect(ActionMailer::Base.deliveries.sole.to).to eq(["new@example.test"])
    end

    it "delivers a CC Money claim" do
      queue("send_cc_money_email", "buyer@example.test", 20, "TOKEN123")

      expect(delivered_token).to eq("TOKEN123")
      expect(ActionMailer::Base.deliveries.sole.to).to eq(["buyer@example.test"])
    end
  end
end
