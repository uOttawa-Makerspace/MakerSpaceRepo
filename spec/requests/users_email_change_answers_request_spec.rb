# frozen_string_literal: true

require "rails_helper"

# What a member is told when asking to change their email address, and who gets a mail. Another account's address
# is answered as a free one; its owner is told by mail.
RSpec.describe "Asking to change the email address", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user, locale: "en") }
  let(:owner) { create(:user, :regular_user, locale: "fr", email: "taken@example.test", name: "Olive Owner") }
  let(:confirmation_sent) { "A confirmation email has been sent to the new email" }

  before do
    ActionMailer::Base.deliveries.clear
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  def ask(address, **options)
    post change_email_users_path(**options),
         params: { new_email: address, confirm_new_email: address, current_password: password }
  end

  def answer = [response.status, response.location, flash.to_hash, session.to_hash.keys.sort]

  def delivered
    perform_enqueued_jobs
    ActionMailer::Base.deliveries
  end

  def text(mail) = CGI.unescapeHTML(mail.body.decoded)

  # The statements of one request, without their values.
  def statements_for(address)
    capture_queries { ask(address) }.map { |sql| sql.gsub(/'(?:[^']|'')*'|\b\d+\b/, "?") }
  end

  describe "a free address" do
    it "is answered on the settings page and mailed a confirmation link, with nothing changed" do
      expect { ask("free@example.test") }.not_to(change { user.reload.email })

      expect(response).to redirect_to(settings_admin_path)
      expect(flash.to_hash).to eq("notice" => confirmation_sent)
      mail = delivered.sole
      expect(mail.to).to eq(["free@example.test"])
      expect(text(mail)).to include("/confirm_edited_email?token=")
    end
  end

  it "treats an address with nothing in it but a null byte as a missing one" do
    ask("\0")

    expect(flash.to_hash).to eq("alert" => "There was a problem with the email, please try sending the email again.")
    expect(delivered).to be_empty
  end

  it "takes the two typed addresses as the same in another letter case, as the admin form does" do
    post change_email_users_path,
         params: { new_email: "Free@example.test", confirm_new_email: "free@example.test", current_password: password }

    expect(delivered.sole.to).to eq(["free@example.test"])
  end

  describe "another account's address" do
    before { owner }

    it "is answered as a free one" do
      ask("free@example.test")
      free = answer

      ask("taken@example.test")

      expect(answer).to eq(free)
      expect(user.reload.email).not_to eq("taken@example.test")
    end

    it "tells its owner, in the owner's language, with no name and no link that changes anything" do
      ask("taken@example.test")

      mail = delivered.sole
      expect([mail.to, mail.subject])
        .to eq([["taken@example.test"], "MakerRepo | Quelqu'un a demandé à utiliser votre courriel"])
      expect(text(mail)).to include("Votre compte l'utilise déjà : rien n'a été changé.")
      expect(text(mail)).not_to include(user.name, user.username, user.email, owner.name)
      expect(text(mail)).not_to include("token=", "/confirm_edited_email", "/reset_password")
      expect(owner.reload.email).to eq("taken@example.test")
    end

    it "writes that mail in English to an owner who chose English" do
      owner.update_columns(locale: "en")

      ask("taken@example.test", locale: "fr")

      mail = delivered.sole
      expect(mail.subject).to eq("MakerRepo | Someone asked to use your email address")
      expect(text(mail)).to include("It is already used by your account, so nothing was changed.")
    end

    it "is recognised in another letter case and with spaces around it" do
      ask("  Taken@Example.TEST ")

      expect(flash.to_hash).to eq("notice" => confirmation_sent)
      mail = delivered.sole
      expect([mail.to, mail.subject.include?("Quelqu'un")]).to eq([["taken@example.test"], true])
    end

    it "is recognised when the account's stored address has capitals" do
      store_email(owner, "Taken@Example.TEST")

      ask("taken@example.test")

      expect(flash.to_hash).to eq("notice" => confirmation_sent)
      expect(delivered.sole.subject).to include("Quelqu'un")
    end

    it "mails the owner at most 3 times an hour, with the same answer every time" do
      addresses = %w[taken@example.test TAKEN@example.test taken@example.test taken@example.test]
      answers = addresses.map do |address|
        ask(address)
        answer
      end

      expect(answers.uniq.size).to eq(1)
      expect(delivered.size).to eq(3)

      travel 61.minutes
      post login_authentication_path, params: { username_email: user.username, password: password }
      ask("taken@example.test")

      expect(delivered.size).to eq(4)
    end

    it "runs the same statements and queues as many mails as for a free address, over the limit too" do
      ask("warm-up@example.test")
      work = %w[free@example.test taken@example.test].map do |address|
        Array.new(4) do
          clear_enqueued_jobs
          [statements_for(address), enqueued_jobs.size]
        end
      end

      expect(work.first.map(&:last)).to eq([1, 1, 1, 0])
      expect(work.last).to eq(work.first)
    end

    it "does not mail an owner whose account is deleted before the mail goes out" do
      ask("taken@example.test")
      owner.soft_delete!

      expect(delivered).to be_empty
    end
  end

  it "takes 10 requests an hour from one member, whatever the addresses, then asks to try again later" do
    10.times { |number| ask("free#{number}@example.test") }
    follow_redirect!
    expect(response.body).to include(confirmation_sent)

    ask("one-more@example.test")
    expect(response).to redirect_to(settings_admin_path)
    expect(flash.to_hash).to eq("alert" => "Too many requests, please try again later.")
    ask("one-more@example.test", locale: "fr")
    expect(flash.to_hash).to eq("alert" => "Trop de demandes. Veuillez réessayer plus tard.")
    expect(delivered.size).to eq(10)

    travel 61.minutes
    post login_authentication_path, params: { username_email: user.username, password: password }
    ask("one-more@example.test", locale: "en")
    expect(flash[:notice]).to eq(confirmation_sent)
  end

  it "does not count the right password of a refused request as a wrong one" do
    16.times { |number| ask("free#{number}@example.test") }
    expect(flash[:alert]).to eq("Too many requests, please try again later.")

    get settings_admin_path
    expect(response).to have_http_status(:ok)
    new_password = "Another4321#x"
    patch change_password_user_path(user.username),
          params: { user: { old_password: password, password: new_password, password_confirmation: new_password } }
    expect(user.reload.authenticate_password(new_password)).to be_truthy
  end

  it "counts the requests of each member on their own" do
    other = create(:user, :regular_user, locale: "en")
    10.times { |number| ask("free#{number}@example.test") }

    post login_authentication_path, params: { username_email: other.username, password: password }
    ask("another@example.test")

    expect(flash.to_hash).to eq("notice" => confirmation_sent)
  end

  describe "the member's own address" do
    it "says so, in either letter case, and sends nothing" do
      ask(user.email.upcase)

      expect(response).to redirect_to(settings_admin_path)
      expect(flash.to_hash).to eq("alert" => "That is already your email address.")
      expect(delivered).to be_empty
    end

    it "says so when the stored address has capitals" do
      store_email(user, user.email.upcase)

      ask(user.email.downcase)

      expect(flash.to_hash).to eq("alert" => "That is already your email address.")
      expect(delivered).to be_empty
    end

    it "says so in French" do
      ask(user.email, locale: "fr")

      expect(flash[:alert]).to eq("C'est déjà votre adresse courriel.")
    end
  end

  it "confirms in French on a French page" do
    ask("free@example.test", locale: "fr")

    expect(flash[:notice]).to eq("Un courriel de confirmation a été envoyé à la nouvelle adresse.")
  end

  # The address stays with the deleted account: the request is answered as any other, and the change is refused
  # when the link in the mail is used.
  describe "the address of a deleted account" do
    before { owner.soft_delete! }

    it "is answered as a free one, and the link mailed to it changes nothing" do
      ask("free@example.test")
      free = answer
      clear_enqueued_jobs

      ask("taken@example.test")

      expect(answer).to eq(free)
      mail = delivered.sole
      expect(mail.to).to eq(["taken@example.test"])
      token = CGI.unescape(text(mail)[/confirm_edited_email\?token=([^"'&\s<]+)/, 1])
      expect { post confirm_edited_email_users_path, params: { token: token } }.not_to(change { user.reload.email })
      expect(flash[:alert]).to start_with("The email could not be updated:")
    end
  end
end
