# frozen_string_literal: true

# Sends the claim email of an unclaimed CC Money purchase again. Rows bought before the buyer's address was recorded
# have none, so the admin gives it and it is recorded; a recorded address cannot be replaced. Each resend revokes the
# links sent before. The mail is the one the shop order sends.
class Admin::CcMoneyClaimEmailsController < AdminAreaController
  def create
    cc_money = CcMoney.find(params[:cc_money_id])
    email = params[:email].to_s.strip

    outcome = cc_money.send_claim_email_to(email, by: current_user)
    if outcome == :sent
      send_claim_mail(cc_money, email)
    else
      flash[:alert] = I18n.t("errors.admin.cc_money_claim_email.#{outcome}")
    end
    redirect_to admin_cc_moneys_path
  end

  private

  # The row's generation was raised under its lock, so the new link replaces every link sent before.
  def send_claim_mail(cc_money, email)
    MsrMailer.send_cc_money_email(email, cc_money.cc, MailedLink.request(cc_money, :cc_claim)).deliver_later
    Rails.logger.info("CC claim email for cc_money #{cc_money.id} resent to #{email} by user #{current_user.id} at #{Time.current.iso8601}")
    flash[:notice] = I18n.t("admin_pages.cc_moneys.flash.claim_sent", cc: cc_money.cc, email: email, at: I18n.l(Time.current, format: :short))
  end
end
