# frozen_string_literal: true

class LockerMailer < ApplicationMailer
  before_action do
    @locker_rental = params[:locker_rental]
    @user = @locker_rental.rented_by
  end

  def locker_requested
    staff_mail(@locker_rental.requested_as_student? ? 'subject_student' : 'subject')
  end

  # Sent to staff when Shopify voided a cash payment of the rental (its order was cancelled): whether the rental went
  # back to awaiting payment, or why it was kept as it is (params[:outcome], LockerRental::PaymentReversals::Reversal).
  def payment_voided
    @locker_payment = params[:locker_payment]
    @outcome = params[:outcome]
    staff_mail('subject', id: @locker_rental.id)
  end

  def locker_assigned
    renter_mail('subject', specifier: @locker_rental.locker.specifier)
  end

  def locker_checkout
    renter_mail('subject', specifier: @locker_rental.locker.specifier)
  end

  # Sent when a locker is cancelled or manually finished by staff
  def locker_cancelled
    # Sometimes requests are cancelled before they're assigned
    if @locker_rental.locker
      renter_mail('subject_with_locker', specifier: @locker_rental.locker.specifier)
    else
      renter_mail('subject_without_locker')
    end
  end

  # Sent automatically when the rental end date passes
  def rental_expired
    renter_mail('subject', specifier: @locker_rental.locker&.specifier)
  end

  def locker_moved
    @moved_locker = params[:moved_locker]
    @moved_date = params[:moved_date]
    renter_mail('subject', specifier: @locker_rental.locker&.specifier)
  end

  private

  # Every mail to the renter goes through here: a soft-deleted or deactivated account gets nothing (checked
  # when the job runs, so a mail queued before the deactivation is dropped too). Returning without calling
  # mail makes the delivery a no-op. The subject is written in the renter's saved language.
  def renter_mail(subject_key, **values)
    return unless @locker_rental.renter_eligible?(lock: false)

    mail(to: @user.email, subject: subject_for(@user.email, subject_key, **values))
  end

  # Mail to staff (locker_requested, payment_voided) is not the renter's: it goes to the team that handles the rental's
  # kind of request.
  def staff_mail(subject_key, **values)
    mail(to: staff_address, subject: subject_for(staff_address, subject_key, **values))
  end

  def staff_address = @locker_rental.requested_as_student? ? 'makerlab@uottawa.ca' : 'ceed@uottawa.ca'
end
