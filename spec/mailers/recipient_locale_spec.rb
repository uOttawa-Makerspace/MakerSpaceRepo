# frozen_string_literal: true

require "rails_helper"

# Mail is rendered in the language the recipient saved on their account. The mailer layout names the language it
# was rendered in (<html lang>), so that is what these examples read.
RSpec.describe ApplicationMailer, type: :mailer, mutant_expression: ["ApplicationMailer*", "ApplicationMailer#mail"] do
  include ActiveJob::TestHelper

  def html_lang(mail) = mail.body.encoded[/<html[^>]*\blang="([^"]*)"/, 1]

  def welcome(user) = MsrMailer.welcome_email(user)

  it "renders a mail to a user who saved French in French" do
    expect(html_lang(welcome(create(:user, locale: "fr")))).to eq("fr")
  end

  it "renders a mail to a user who saved English in English, even when the request is French" do
    I18n.with_locale(:fr) { expect(html_lang(welcome(create(:user, locale: "en")))).to eq("en") }
  end

  it "renders a mail to a user with no saved language in the default language" do
    expect(html_lang(welcome(create(:user)))).to eq("en")
  end

  def cc_order(address) = MsrMailer.send_cc_money_email(address, 20, "TOKEN")

  it "matches the address without regard to case" do
    user = create(:user, locale: "fr")
    expect(html_lang(cc_order(user.email.upcase))).to eq("fr")
  end

  it "renders a mail to an address with no account in the default language" do
    create(:user, locale: "fr")
    expect(html_lang(cc_order("nobody@example.com"))).to eq("en")
  end

  it "renders a mail to a member in the language they saved, subject included" do
    user = create(:user, locale: "fr")
    mail = cc_order(user.email)
    expect([html_lang(mail), mail.subject]).to eq(["fr", "Votre commande de Crédits du CGEC (CC)"])
  end

  it "renders a mail to a team address in the default language, even when an account with that address saved French" do
    create(:user, locale: "fr", email: "makerspace@uottawa.ca")
    mail = cc_order("MakerSpace@uOttawa.ca")
    expect([html_lang(mail), mail.subject]).to eq(["en", "Your CEED Credits (CC) order"])
  end

  it "renders a mail to the maintenance address in the default language, even when an account with it saved French" do
    create(:user, locale: "fr", email: "printers@example.com")
    Setting.maintenance_email = "printers@example.com"
    expect(html_lang(cc_order("printers@example.com"))).to eq("en")
  end

  it "renders a mail sent with locale: in that language, whatever account the address belongs to" do
    create(:user, locale: "en", email: "taken@example.com")
    user = create(:user, locale: "fr")
    expect(html_lang(MsrMailer.email_confirmation_email("taken@example.com", user, "T"))).to eq("fr")
  end

  it "falls back to the recipient's language when locale: is blank" do
    create(:user, locale: "fr", email: "other@example.com")
    expect(html_lang(MsrMailer.email_changed_email(create(:user), "other@example.com"))).to eq("fr")
  end

  it "renders a mail in the default language, not the request's, when the address has no account" do
    I18n.with_locale(:fr) { expect(html_lang(cc_order("nobody@example.com"))).to eq("en") }
  end

  it "renders a mail to several addresses in the default language, even when the first one's account saved French" do
    user = create(:user, locale: "fr")
    expect(html_lang(cc_order([user.email, "nobody@example.com"]))).to eq("en")
  end

  it "renders a mail to one address given as a list in that account's language" do
    user = create(:user, locale: "fr")
    expect(html_lang(cc_order([user.email]))).to eq("fr")
  end

  it "knows a team address written with spaces around it" do
    create(:user, locale: "fr", email: "makerspace@uottawa.ca")
    expect(html_lang(cc_order(" makerspace@uottawa.ca "))).to eq("en")
  end

  it "writes the subject a mail names, in the recipient's language" do
    request = create(:locker_rental, :reviewing)
    request.update!(state: :cancelled, decided_by: create(:user, :staff))
    request.rented_by.update_columns(locale: "fr")

    mail = LockerMailer.with(locker_rental: LockerRental.find(request.id)).locker_cancelled

    expect(mail.subject).to eq("Votre demande de location de casier a été annulée")
  end

  it "writes a subject built before the mail in the recipient's language, with its values" do
    user = create(:user, locale: "fr")
    printer = create(:printer)

    mail = MsrMailer.print_failed(printer, user, "Spool ran out")

    expect(mail.subject).to eq(I18n.t("msr_mailer.print_failed.subject", locale: :fr, printer: printer.number))
    expect(mail.subject).to include(printer.number.to_s)
  end

  it "writes a bilingual subject in French then English, with its values, whatever the request's language" do
    job_order = create(:job_order, user: create(:user, locale: "en"))

    subjects = %i[fr en].map do |request_locale|
      I18n.with_locale(request_locale) { JobOrderMailer.send_job_decision_confirmation(job_order.id, false).subject }
    end

    expect(subjects).to eq(["Votre refus de la commande ##{job_order.id} est enregistré // " \
                            "Your decline of job order ##{job_order.id} is recorded"] * 2)
  end

  it "does not send the language it was given as a header of the mail" do
    mail = MsrMailer.email_confirmation_email("new@example.com", create(:user, locale: "fr"), "T")

    expect([html_lang(mail), mail.header["locale"]]).to eq(["fr", nil])
  end

  it "leaves the thread's language as it was after rendering" do
    welcome(create(:user, locale: "fr"))
    expect(I18n.locale).to eq(:en)
  end

  it "renders a mail queued with deliver_later in the recipient's language, not the enqueuing request's" do
    user = create(:user, locale: "fr")
    ActionMailer::Base.deliveries.clear

    I18n.with_locale(:en) { MsrMailer.welcome_email(user).deliver_later }
    perform_enqueued_jobs

    expect(html_lang(ActionMailer::Base.deliveries.last)).to eq("fr")
  end
end
