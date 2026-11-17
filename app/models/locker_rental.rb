# frozen_string_literal: true

# Describes a locker ownership lifecycle. Goes from under review to active, or
# under review to payment to active. Can be cancelled by admins at any time. Can
# be cancelled by users if still under review
class LockerRental < ApplicationRecord
  include ApplicationHelper
  # Fetch checkout url via shopify
  include ShopifyConcern
  include CheckoutRecords

  # Associated when assigned
  belongs_to :locker, optional: true
  belongs_to :preferred_locker, class_name: 'Locker', optional: true
  # Unscoped from User's default scope (deleted = false) so a soft-deleted renter still loads: staff can
  # still cancel such a rental and see who it belonged to. Whether a renter may HOLD a locker is the
  # explicit renter_eligible? rule below, never an accident of the association returning nil.
  belongs_to :rented_by, -> { unscope(where: :deleted) }, class_name: 'User'
  # Never deleted with the rental: a payment is a financial record.
  has_many :locker_payments
  belongs_to :decided_by, class_name: 'User', optional: true
  belongs_to :course_name, optional: true

  before_validation :set_cancellation_date, if: :cancelled?

  # Nor is the Shopify draft order synced from a callback (an HTTP call inside the caller's transaction, holding
  # the rental row lock): the cancelling path calls #sync_shopify_draft_order_after_commit after the commit.
  # The state-change and move mails are NOT sent from a callback: a callback runs inside the caller's
  # transaction (the Shopify webhook's, the staff update's), and Active Job here enqueues immediately
  # (enqueue_after_transaction_commit is false), so a rollback would still send the mail. The code paths
  # that change state call #notify_after_commit explicitly, which delivers after the outermost commit.

  # Virtual attribute to handle the 'Indefinite' checkbox from the forms
  attr_accessor :indefinite

  enum :state,
       {
         # Users submitted, not approved by admin
         reviewing: 'reviewing',
         # Approved by admin, waiting for payment confirm
         await_payment: 'await_payment',
         # Approved and paid, or assigned directly by admin
         active: 'active',
         # Cancelled, no longer assigned
         cancelled: 'cancelled'
       },
       validate: true,
       default: :reviewing

  # Shares the enum with the other class,
  # not really work making a whole concern for one enum
  enum :requested_as,
       { staff: 'staff', student: 'student', general: 'general' },
       prefix: true

  # specifier is a string, call #squish on it
  normalizes :specifier, with: ->(specifier) { specifier.squish }

  # When submitting a request, ensure only one is present
  validate :only_one_request_per_user, on: :create
  def only_one_request_per_user
    # If this request is under review, and another by same user is also under review
    if pending? &&
         LockerRental.where(rented_by: rented_by).exists?(
           state: %i[reviewing await_payment]
         )
      errors.add(:rented_by, :request_under_review)
    end
  end

  # If rental was approved and sent to checkout or assignment, don't double
  # assign lockers of same locker type if assigned
  validates :locker,
            uniqueness: {
              conditions: -> { reserves_locker }
            },
            allow_nil: true,
            if: :reserves_locker?
  validates :locker, presence: true, if: :reserves_locker?

  RESERVED_LOCKER_INDEX = 'index_locker_rentals_on_locker_id_reserved'

  # Two simultaneous assignments of one locker can both pass the uniqueness validation; the partial unique index
  # lets only one through. The other is refused with the validation's own message instead of an error page.
  # The savepoint keeps an enclosing transaction usable after the refused insert. It fails like any validation:
  # `save` returns false, `save!` raises RecordInvalid.
  def create_or_update(...)
    self.class.transaction(requires_new: true) { super }
  rescue ActiveRecord::RecordNotUnique => e
    raise unless e.message.include?(RESERVED_LOCKER_INDEX)

    errors.add(:locker, :taken)
    raise ActiveRecord::RecordInvalid, self
  end

  # Active rentals require an owned_until date unless explicitly marked as indefinite.
  # The virtual attribute `indefinite` lifts the requirement.
  validates :owned_until, presence: true, if: -> { active? && indefinite != '1' }

  # If state ever changes from request, record who did it
  # Which staff member approved the request, or if owner cancelled the request
  validates :decided_by, presence: true, unless: :reviewing?

  # A cancelled rental goes back through payment (await_payment), or straight to active when staff or an admin make
  # the change (e.g. cash paid at the desk). decided_by is the acting user (the controller sets it on every update).
  validate :cancelled_only_returns_to_payment, if: -> { state_changed? && state_was == 'cancelled' }
  def cancelled_only_returns_to_payment
    return if await_payment? || (active? && decided_by&.staff?)

    errors.add(:state, :cancelled_cannot_change)
  end

  # A rental is not sent (back) to awaiting payment while a payment on it is held for a reason that means the renter
  # already paid for it (PAID_TWICE_HOLD_REASONS): staff settle that payment first, so the renter is never asked to pay
  # again. A duplicate of an earlier payment (already_paid) does not block it.
  validate :held_payments_decided, if: :entering_await_payment?
  def held_payments_decided
    errors.add(:state, :held_payment_undecided) if holds_paid_payment?
  end

  # Whether a payment that paid for the rental itself is held (PAID_TWICE_HOLD_REASONS): the one rule behind refusing a
  # move into awaiting payment and refusing a new pay link, so the renter is never asked to pay twice.
  def holds_paid_payment? = locker_payments.held.where(hold_reason: PAID_TWICE_HOLD_REASONS).exists?

  # Track when rental was finished
  validates :cancelled_at, presence: true, if: :cancelled?

  # Locker rental always has an owner
  validates :rented_by, presence: true

  # Only an eligible renter (row exists, not soft-deleted, not deactivated) can be given a locker: not when
  # the rental is created, not when it is reassigned (rented_by_id changes), and not when an existing one
  # (e.g. a reviewing request of a user deactivated since) is activated or sent to payment. Other changes
  # (cancelling, ending, notes) stay possible so staff can clean up.
  validate :rented_by_eligible, if: -> {
    new_record? || rented_by_id_changed? || (state_changed? && (active? || await_payment?))
  }
  def rented_by_eligible
    return if rented_by.nil? # the presence validation reports a missing renter
    return if renter_eligible?

    errors.add(:rented_by, rented_by.deleted? ? :deleted : :deactivated)
  end

  # The one eligibility rule. The renter row is read FOR SHARE: it conflicts with the FOR NO KEY UPDATE
  # that User#deactivate! (and soft delete) take, so a deactivation either commits first (and this sees
  # it) or waits for this transaction (the validations run inside save's transaction, and the webhook's),
  # instead of interleaving. (The foreign-key check takes only FOR KEY SHARE, which does not conflict.)
  # pick, not exists?, so the lock clause is certainly emitted.
  # lock: false is for read-only callers outside a transaction (mail, the expiry task): same rule, no row lock.
  def renter_eligible?(lock: true)
    # A renter not saved yet (a built record) has no row to read or lock; judge its attributes.
    return !rented_by.deleted? && rented_by.deactivated_at.nil? if rented_by_id.blank? && rented_by&.new_record?
    return false if rented_by_id.blank?

    renters = User.eligible_renters.where(id: rented_by_id)
    renters = renters.lock('FOR SHARE') if lock
    renters.pick(:id).present?
  end

  # If rented by a GNG student, make sure details are given
  validates :course_name, presence: true, if: :requested_as_student?
  validates :section_name, presence: true, if: :requested_as_student?
  # This is now group number, but I kept it this just in case
  validates :team_name, presence: true, if: :requested_as_student?

  # Scopes to aid sorting rentals
  scope :pending, -> { where(state: %i[reviewing await_payment]) }
  scope :reserves_locker, -> { where(state: %i[await_payment active]) }
  scope :assigned, -> { where(state: :active) }

  # An expired rental is announced only while its end is this recent. Older ones are not mailed (the renter was
  # not told at the time and a notice now would be noise); staff chase those by hand.
  EXPIRY_NOTICE_WINDOW = 14.days
  # The notice query looks back one more day than the window (15 days in all). A run that is a day late, and the
  # first run after the data migration that marks everything older than the window as notified, then lose no rental.
  EXPIRY_NOTICE_GRACE = 1.day

  # Active rentals whose owned_until fell within EXPIRY_NOTICE_WINDOW (plus the grace day) and whose renter has not been told.
  scope :expiry_notice_due, lambda { |now = Time.current|
    active.where(owned_until: (now - EXPIRY_NOTICE_WINDOW - EXPIRY_NOTICE_GRACE)..now).where(notified_of_cancellation_at: nil)
  }

  # Mails the renter of each rental in expiry_notice_due once. The rental is claimed first (a conditional update
  # on notified_of_cancellation_at IS NULL), and the mail is enqueued only by the run whose update changed the
  # row, so overlapping runs send one mail per rental. A rental without a mailable, eligible renter is skipped as a
  # whole and left unrecorded, so staff still see it as one to chase. +log+ receives one line per rental (its id,
  # never the renter's details). Returns the number notified.
  def self.notify_expired_rentals!(log: ->(line) { Rails.logger.info("[LockerRental] #{line}") })
    count = 0
    expiry_notice_due.find_each do |rental|
      next unless rental.rented_by&.email.present?

      unless rental.renter_eligible?(lock: false)
        log.call("Skipped Locker Rental ##{rental.id}: renter is deactivated or deleted, not notified")
        next
      end

      # Claim through the due scope: a rental renewed or cancelled since it was loaded is no longer due.
      claimed_at = Time.current
      claimed = expiry_notice_due(claimed_at).where(id: rental.id, notified_of_cancellation_at: nil)
                                             .update_all(notified_of_cancellation_at: claimed_at)
      next unless claimed == 1

      begin
        LockerMailer.with(locker_rental: rental).rental_expired.deliver_later
      rescue StandardError
        # nothing was enqueued: release our claim (and only ours) so the next run mails it
        where(id: rental.id, notified_of_cancellation_at: claimed_at).update_all(notified_of_cancellation_at: nil)
        raise
      end
      where(id: rental.id, notified_of_cancellation_at: claimed_at).update_all(contacted_for_clearance: true)

      count += 1
      log.call("Sent expiration notice for Locker Rental ##{rental.id} (Locker ##{rental.locker&.specifier})")
    end
    count
  end
  
  # Added this missing scope so the admin controller can exclude cancelled rentals
  scope :not_cancelled, -> { where.not(state: :cancelled) }

  # Rentals with at least one payment staff still have to decide on (LockerPayment status held). The single
  # rule behind the staff list section, the badge in the tables and the alert on the rental page.
  scope :with_held_payment, lambda {
    where(LockerPayment.held.where('locker_payments.locker_rental_id = locker_rentals.id').arel.exists)
  }

  # Records one Shopify order that paid this rental, in one transaction, and applies it when it can be.
  # Idempotent on the order id (INSERT ... ON CONFLICT DO NOTHING): a retry returns nil and changes, mails
  # and reports nothing. Returns the LockerPayment (applied or held), or nil for a duplicate.
  #   applied: the rental becomes active if it is not (owned_until defaulted, activation mail)
  #   held (reason recorded, rental untouched, reported once): rental cancelled, paid through a checkout of this
  #     rental that was voided (checkout_void), renter not eligible (deactivated / soft-deleted / missing), the
  #     rental cannot be activated (not_activatable), or it is already active and paid (already_paid: a duplicate)
  # `malformed_amounts`: names of the figures the caller could not read (it stored nil for them); reported once,
  # after the commit, only for a new payment row (a replay reports nothing), like a held payment.
  # Serialised per rental by the row lock, so two simultaneous deliveries cannot both apply.
  # `draft_gid`: the draft the order was paid through, when the order names it; it is stored with the payment, and an
  # applied payment pays that draft's checkout (#record_checkout_paid).
  def record_payment(shopify_order_id:, paid_at: Time.current, amount: nil, currency: nil, order_total: nil, malformed_amounts: [],
                     draft_gid: nil)
    payment = nil
    transaction do
      lock!
      status, reason = new_payment_status(draft_gid)
      payment = insert_payment(
        shopify_order_id: shopify_order_id.to_s, shopify_draft_order_id: draft_gid, paid_at: paid_at, amount: amount,
        currency: currency, order_total: order_total, status: status, hold_reason: reason
      )
      payment = apply_new_payment(payment, status, paid_at, malformed_amounts, draft_gid) if payment
    end
    payment
  end

  # Hold reasons that assigning (or reactivating) can cure; a payment held because the rental was cancelled is
  # only ever refunded or dismissed.
  SETTLEABLE_HOLD_REASONS = %w[renter_ineligible not_activatable].freeze

  # Held payments that paid for the rental itself (not a duplicate): while one is held, asking the renter to pay again
  # could charge them twice.
  PAID_TWICE_HOLD_REASONS = [*SETTLEABLE_HOLD_REASONS, 'rental_cancelled', 'checkout_void'].freeze

  # Already paid for: an active rental with a paid_at. paid_at is only ever written for an applied payment (or
  # predates payment rows: legacy rentals), so it alone tells; a held payment never switches this off. A renewal
  # passes through await_payment, where it is not active, so its payment is applied.
  def already_paid?
    active? && paid_at.present?
  end

  # Staff assigned this rental active: ONE of its held payments (the oldest that this can cure) is now the
  # applied payment. Any other held payment stays held on purpose: a second charge for the same rental is a
  # duplicate, and must stay visible so staff refund it. Call inside the transaction of the assigning save.
  # Returns the number of payments applied (0 or 1).
  def settle_held_payments!(by: nil)
    # Oldest first; one lost to a concurrent refund/dismiss (mark_applied! is a conditional UPDATE) is skipped
    # and the next curable one is tried. At most one is ever applied.
    locker_payments.held.where(hold_reason: SETTLEABLE_HOLD_REASONS).order(:paid_at, :id).each do |payment|
      return 1 if payment.mark_applied!(by: by)
    end
    0
  end

  # The amount of this rental's own LOCKER line in a paid order's line_items (price x quantity - discount), or
  # nil when it cannot be told reliably (no line matches). Never the order total, which may include a
  # membership or CC money. The line is recognised the way the draft order was built (see
  # #shopify_draft_order_line_items): in production by its variant, elsewhere by its title.
  # The discount is the sum of the line's discount_allocations[].amount (what Shopify's orders/paid carries,
  # order-level discounts included); only when that array is absent does the legacy total_discount apply, so the
  # same discount is never counted twice.
  # Raises ArgumentError for a malformed amount (the webhook stores nil and reports it).
  def locker_line_amount(line_items)
    lines = locker_lines(line_items)
    return nil if lines.empty?

    LockerPayment.money(lines.sum { |line| line_amount(line) })
  rescue TypeError
    raise ArgumentError, 'malformed line item'
  end

  # Expired if a locker is active (not cancelled or unpaid) and time has passed owned_until
  def expired?
    # Only expired if active, has an owned_until date, and it has passed
    active? && owned_until && owned_until <= DateTime.current
  end

  # Active with no end date: the rental never expires
  def indefinite?
    active? && owned_until.nil?
  end

  def renewable?
    active? && expired?
  end

  # How long was this expired for
  def expired_since
    # If there's a cancellation date, give that
    # else owned_until if it's expired
    cancelled_at || (owned_until if expired?)
  end

  # If expired for more than a week. Expired if owned_until or cancelled_at is
  # one week old
  def overdue?
    expired? && expired_since && expired_since < 1.week.ago
  end

  # Is a rental not confirmed yet? Usually means users can cancel rental
  def pending?
    reviewing? || await_payment?
  end

  # Does rental have a locker reserved? Payment pending and active rentals
  # reserve a locker and prevent double-assignment
  def reserves_locker?
    await_payment? || active?
  end

  # Records when the rental was cancelled: at the moment its state becomes cancelled (or when a cancelled
  # rental has no date yet), and left alone by later saves of an already cancelled rental.
  def set_cancellation_date
    self.cancelled_at = Time.current if state_changed? || cancelled_at.nil?
  end

  # Mails for the LAST save of this record (a state change, or a move of an active rental), delivered after
  # the outermost transaction commits, or at once when none is open; dropped if it rolls back. Call it right
  # after the save that changed the state, from the code path that made the change (the webhook payment,
  # the staff create/update, renew). Nothing is sent by saving alone.
  def notify_after_commit
    mails = notification_mails
    return if mails.empty?

    ActiveRecord.after_all_transactions_commit { mails.each(&:deliver_later) }
  end

  # Per transition (unchanged from when this was an after_save): the mail for the new state, or the
  # moved mail for a locker/date change of an already active rental. Built (not sent) from the
  # saved changes, so they are captured before another save overwrites them.
  def notification_mails
    if saved_change_to_state? then [state_change_mail]
    elsif saved_move_of_active_rental? then [moved_mail]
    else []
    end
  end

  # EVERY code path that cancels a rental, or puts one back into await_payment (renewal, staff moving an active or
  # cancelled rental back), must call this after its transaction has committed, or the rental keeps a payable Shopify
  # invoice (a late payment would then only be caught as a held payment, a second charge for the renter).
  # Current callers: LockerRentalsController#update and #renew.
  #
  # THE rule for the stored draft when the state changes, after a save that did it: the draft is classified by the one
  # shared rule (Payments::ShopifyAdapter::DraftRemoval, the same classification JobOrder uses). Call it AFTER the transaction has
  # committed (no row lock is held during the HTTP call). The state change is already committed, so a Shopify failure
  # cannot undo it. What the stored id becomes follows the outcome:
  #   deleted / gone  the id is forgotten (nothing left to remove)
  #   completed       the draft is PAID (it became an order, the payment record), never deleted, no report. Ending a
  #                   rental keeps the id (the record of the payment); a rental that starts a NEW term forgets it, so the
  #                   new term gets its own draft
  #   still open      a payable invoice that could not be deleted: reported, id kept, false returned; a payment that
  #                   still arrives is recorded as held for staff to refund
  # An exception (HTTP, timeout, configuration, no answer) is the same failure. Returns true when there was nothing
  # to do or nothing is left to remove.
  #
  # After any other state change (a new term, back to review, assigned active), a stored draft whose voided checkout
  # is queued for removal is removed by LockerRental::VoidedDraftCleanup instead (one attempt now; the recurring
  # cleanup retries until Shopify settles it, and reports what it leaves): true, as nothing is left for the caller to
  # warn about; #old_draft_queued? tells whether the removal is still to be done in the background.
  def sync_shopify_draft_order_after_commit
    @old_draft_queued = false # set again by #settle_left_draft, so a reused instance never keeps an old answer
    gid = shopify_draft_order_id
    return true unless gid.present? && saved_change_to_state?
    return settle_left_draft(gid) unless cancelled?

    settle_removed_draft(gid, Payments::ShopifyAdapter::DraftRemoval.call(gid), new_term: false)
    true
  rescue StandardError => e
    report_checkout_failure(e, 'delete_shopify_draft_order')
    false
  end

  # After #sync_shopify_draft_order_after_commit: whether the rental's old draft is still queued for removal, because
  # Shopify did not settle it in this attempt (the recurring cleanup retries it).
  def old_draft_queued? = @old_draft_queued == true

  # Whether the last save sent the rental back to payment for a new term (from active, or from cancelled).
  def started_new_term? = saved_change_to_state? && await_payment? && %w[active cancelled].include?(state_before_last_save)

  # Whether the stored draft `gid` is the invoice the database backs: the rental is waiting for payment and its stored
  # shopify_draft_order_id is this draft. Any other draft of a rental is one nobody can still be asked to pay.
  def self.backs_draft?(gid, state:, stored_gid:) = state.to_s == 'await_payment' && stored_gid == gid

  def backs_draft?(gid) = self.class.backs_draft?(gid, state: state, stored_gid: shopify_draft_order_id)

  class OrphanDraftRefused < StandardError; end

  # LockerRental::DraftSweep's decision about the listed draft `gid` marked for rental `rental_id`, made AND carried out
  # under ONE row lock (a rental can be moved back to await_payment meanwhile): the rental is re-read, and only a draft
  # it does not back is deleted (never one Shopify reports paid), then the stored id is dropped when it is this draft.
  # No rental row is deleted or changed otherwise. A rental whose row is gone has no lock to take: its draft is settled
  # the same way. Returns a ShopifyDraftSweep::Outcome: done(:kept | :deleted | :cleared), or refused (:delete_cap when
  # `may_delete` is false and the draft is not backed, :draft_not_voidable, :busy, :deadlock).
  def self.reconcile_orphan_draft!(rental_id, gid, may_delete:)
    own_transaction('LockerRental.reconcile_orphan_draft!') do
      rental = lock.find_by(id: rental_id)
      next ShopifyDraftSweep::Outcome.done(:kept) if rental&.backs_draft?(gid)
      next ShopifyDraftSweep::Outcome.refused(:delete_cap) unless may_delete

      outcome = settle_orphan_draft(gid, "the draft order is not marked for locker rental ##{rental_id} of this environment") do |tags|
        marked_for?(tags, rental_id)
      end
      if rental && outcome != :kept
        rental.forget_draft_order_id(gid)
        rental.void_checkout_record(gid)
      end
      ShopifyDraftSweep::Outcome.done(outcome)
    end
  rescue ActiveRecord::LockWaitTimeout => e
    ShopifyDraftSweep::Outcome.refused(:busy, e)
  rescue ActiveRecord::Deadlocked => e
    ShopifyDraftSweep::Outcome.refused(:deadlock, e)
  rescue OrphanDraftRefused => e
    ShopifyDraftSweep::Outcome.refused(:draft_not_voidable, e)
  end

  # :kept (paid: it became an order, the payment record), :cleared (Shopify no longer has it) or :deleted. The draft is
  # fetched first and must carry tags the block accepts (this environment's tag and the expected marker, or none); a
  # paid draft is never sent a delete. Refuses (OrphanDraftRefused) anything else.
  def self.settle_orphan_draft(gid, refusal)
    state, draft = Payments::ShopifyAdapter::DraftOrders.fetch_or_raise(gid)
    return :cleared if state == :gone
    raise OrphanDraftRefused, refusal unless yield(draft['tags'])
    return :kept if Payments::ShopifyAdapter::DraftStatus.paid?(draft)
    raise OrphanDraftRefused, "the draft order has the unknown status #{draft['status'].inspect}" unless Payments::ShopifyAdapter::DraftStatus.payable?(draft)

    delete_orphan_draft(gid)
  end

  def self.delete_orphan_draft(gid)
    result = Payments::ShopifyAdapter::DraftRemoval.call(gid)
    return { deleted: :deleted, gone: :cleared, completed: :kept }.fetch(result.outcome) unless result.outcome == :open

    raise OrphanDraftRefused, "Shopify did not delete the draft order: #{result.user_errors.map { |e| e['message'] }.join(', ')}"
  end
  private_class_method :delete_orphan_draft

  # Forgets the stored draft id, only if it is still `gid` (a conditional UPDATE, never over a newer draft).
  # Public for .reconcile_orphan_draft!.
  def forget_draft_order_id(gid)
    self.class.where(id: id, shopify_draft_order_id: gid).update_all(shopify_draft_order_id: nil)
    @attributes.write_from_database('shopify_draft_order_id', nil) if shopify_draft_order_id == gid
  end

  # The pay link of the rental's open checkout record (CheckoutRecords), fetched from Shopify. Returns nil if the API
  # call fails or checkout is not possible now. The draft of the open checkout is just fetched. When there is none,
  # the checkout is claimed in the database first, then its draft is made on Shopify outside any lock (no HTTP call
  # runs under the row lock) and kept only if, under the row lock, the rental is still awaiting payment and the claim
  # has no other draft: a cancel that committed meanwhile would otherwise leave a payable draft on a cancelled rental.
  # A draft that is not kept is removed again, after the lock is released.
  def checkout_link
    @checkout_state = :unavailable
    return nil unless await_payment?

    unless renter_eligible?(lock: false) # never a draft for a deleted or deactivated renter
      @checkout_state = :ineligible
      return nil
    end

    open_checkout_link
  rescue StandardError => e
    # Never into the page: reported, and the page says checkout is unavailable.
    @checkout_state = :unavailable
    report_checkout_failure(e, 'checkout_link')
    nil
  end

  class UnknownDraftStatus < StandardError; end

  # Why the last #checkout_link gave what it gave: :link, :processing (a paid draft awaits the payment record, or a
  # payment for the rental is held for staff),
  # :ineligible (the renter is deactivated or deleted), :unexpected_status (the stored draft has a status that is
  # neither payable nor paid; staff must clear it) or :unavailable.
  attr_reader :checkout_state

  # For the view
  def state_icon
    LockerRental.state_icon(state)
  end

  def self.state_icon(state)
    case state
    when 'active'
      'fa-lock'
    when 'cancelled'
      'fa-clock-o text-danger'
    else
      ''
    end
  end

  # Display-only "latest applied payment" (GREATEST), written only when a payment becomes applied.
  # One UPDATE with GREATEST in SQL (never the in-memory value, which may be stale).
  def stamp_paid_at(time)
    sql = self.class.sanitize_sql_array(
      ['UPDATE locker_rentals SET paid_at = GREATEST(paid_at, ?) WHERE id = ? RETURNING paid_at', time, id]
    )
    # exec_query, not select_value: a write, so it clears the query cache (a cached read of this rental in the
    # same request must see the new paid_at)
    row = self.class.connection.exec_query(sql).first
    @attributes.write_from_database('paid_at', row && row['paid_at'])
  end

  # Sets the end date on a saved rental. A later date (or one side being open-ended) makes the earlier expiry
  # notice history: the next expiry has to be announced again, so the notice flags are cleared with it.
  # Every writer of owned_until on a saved rental calls this (or #extend_until) instead of assigning the
  # column. Call it on a row you have just locked (lock!, with_lock): the flags are read from this instance.
  def assign_owned_until(date)
    self.owned_until = date
    return unless notified_of_cancellation_at.present? && owned_until_moved_later?

    self.notified_of_cancellation_at = nil
    self.contacted_for_clearance = false
  end

  # Locks and reloads the row, then saves the new end date (and any other attributes) with the notice reset.
  # Returns whether it saved.
  def extend_until(date, **attributes)
    with_lock do
      assign_attributes(attributes)
      assign_owned_until(date)
      save
    end
  end

  private

  def entering_await_payment? = persisted? && state_changed? && await_payment?

  def owned_until_moved_later?
    persisted? && will_save_change_to_owned_until? &&
      (owned_until.nil? || owned_until_was.nil? || owned_until > owned_until_was)
  end

  # The status and hold reason a newly paid order gets, read under the row lock (#record_payment). `draft_gid` is the
  # draft the order was paid through, or nil.
  def new_payment_status(draft_gid)
    reason = unpayable_reason(draft_gid)
    reason ? ['held', reason] : ['applied', nil]
  end

  # Why a newly paid order cannot be applied to the rental, or nil when it can.
  def unpayable_reason(draft_gid)
    return 'rental_cancelled' if cancelled?
    return 'checkout_void' if voided_checkout?(draft_gid)
    return 'renter_ineligible' unless renter_eligible?

    # already active and already paid for: this one is a duplicate charge (a renewal goes through await_payment)
    'already_paid' if already_paid?
  end

  # Inserts the payment row unless the order id is already recorded, with its entry in the payments ledger, in one
  # statement (LockerPayment.insert_with_ledger_entry). The new LockerPayment, or nil for a duplicate.
  def insert_payment(**attributes)
    payment_id = LockerPayment.insert_with_ledger_entry(
      locker_rental_id: id, **attributes, resolved_at: (Time.current if attributes[:status] == 'applied')
    )
    LockerPayment.find(payment_id) if payment_id
  end

  # What a NEW payment row does to the rental, in #record_payment's transaction. Returns the payment, which is
  # held as not_activatable when the rental could not be activated.
  def apply_new_payment(payment, status, paid_at, malformed_amounts, draft_gid)
    payment = activate_and_notify(payment) if status == 'applied' && !active?
    payment.applied? ? record_applied_payment(paid_at, draft_gid) : record_held_payment(payment, draft_gid)
    report_malformed_amounts(payment, malformed_amounts)
    payment
  end

  # Display-only "latest payment", moved only by an APPLIED payment: a held one (cancelled rental, ineligible renter)
  # must not show the renter "Paid on". The checkout it was paid through is paid, for the term the rental now ends.
  def record_applied_payment(paid_at, draft_gid)
    stamp_paid_at(paid_at)
    record_checkout_paid(draft_gid)
  end

  # A held payment still says what happened to the money: the checkout of the draft the order names is paid (keeping
  # its term). One paid through a voided checkout also has the rental forget that draft when it still stores it (the
  # payment keeps its id), as the voided draft cleanup would. Reported once.
  def record_held_payment(payment, draft_gid)
    record_checkout_paid(draft_gid, term: nil) if draft_gid
    forget_draft_order_id(draft_gid) if payment.checkout_void?
    report_held_payment(payment)
  end

  def activate_and_notify(payment)
    payment = activate_for_payment(payment)
    notify_after_commit if payment.applied?
    payment
  end

  # This rental's locker lines among a paid order's line_items: none when line_items is not an Array or the
  # rental has no locker.
  def locker_lines(line_items)
    return [] unless line_items.is_a?(Array)

    matcher = locker_line_matcher
    return [] unless matcher

    line_items.select { |line| line.is_a?(Hash) && matcher.call(line) }
  end

  # price x quantity - discount of one line; a missing quantity is 1 and a missing price 0.
  def line_amount(line)
    quantity = line['quantity'].presence ? Integer(line['quantity'].to_s) : 1
    (LockerPayment.money(line['price']) || 0) * quantity - line_discount(line)
  end

  # The mail for the state the last save moved to.
  def state_change_mail
    mailer = LockerMailer.with(locker_rental: self)
    case state.to_sym
    when :await_payment then mailer.locker_checkout
    when :active then mailer.locker_assigned
    when :cancelled then mailer.locker_cancelled
    when :reviewing then mailer.locker_requested
    else raise "Unknown state #{state.to_sym}"
    end
  end

  # The last save moved the locker or the end date of a rental that is active.
  def saved_move_of_active_rental?
    active? && (saved_change_to_locker_id? || saved_change_to_owned_until?)
  end

  def moved_mail
    LockerMailer.with(
      locker_rental: self,
      moved_locker: Locker.find_by(id: saved_change_to_locker_id&.first),
      moved_date: saved_change_to_owned_until
    ).locker_moved
  end

  # The stored draft `gid` after a state change other than a cancel: the cleanup of its voided checkout when one is
  # queued; else, when a new term began, removed here as on a cancel (a draft with no checkout record, or a paid one).
  def settle_left_draft(gid)
    queued = payment_checkouts.cleanup_pending.where(provider: PROVIDER, provider_id: gid)
    queued.exists? ? run_queued_cleanup(queued) : remove_new_term_draft(gid)
    true
  end

  # One attempt of the voided draft cleanup now; remembers whether the draft is still queued (#old_draft_queued?).
  def run_queued_cleanup(queued)
    VoidedDraftCleanup.run(queued)
    @old_draft_queued = queued.exists?
  end

  # Last term's stored draft with no queued cleanup, removed as on a cancel; nothing to do outside a new term.
  def remove_new_term_draft(gid)
    return unless started_new_term?

    settle_removed_draft(gid, Payments::ShopifyAdapter::DraftRemoval.call(gid), new_term: true)
  end

  # What the stored draft id becomes after Shopify's answer to the delete (see #sync_shopify_draft_order_after_commit).
  def settle_removed_draft(gid, result, new_term:)
    case result.outcome
    when :deleted, :gone then forget_gone_draft(gid)
    when :completed then settle_paid_draft(gid, new_term:)
    else
      raise DraftOrderNotDeleted,
            "Shopify did not delete the open draft order #{gid}: #{result.user_errors.map { |e| e['message'] }.join(', ')}"
    end
  end

  # Shopify deleted the draft or no longer has it: the id is forgotten and its checkout record voided, together.
  def forget_gone_draft(gid)
    transaction do
      forget_draft_order_id(gid)
      void_checkout_record(gid)
    end
  end

  # A paid draft is never deleted, and its checkout record is paid. Ending a rental keeps the id (the record of the
  # payment); a rental that starts a new term forgets it.
  def settle_paid_draft(gid, new_term:)
    transaction do
      forget_draft_order_id(gid) if new_term
      pay_checkout_record(gid)
    end
  end

  # THE place a link is served from: fetch the open checkout's draft `gid`, classify it, serve it only when payable.
  # The url, nil (no link; #checkout_state says why) or :gone (Shopify no longer has it).
  #   payable (OPEN, INVOICE_SENT)  the invoice url
  #   COMPLETED                     the payment was received and is being processed (webhook lag, or a held payment):
  #                                 no link, never a second invoice, never deleted
  #   any other status              no link; reported once per draft per day so staff can clear it
  def served_link(gid)
    state, draft = fetch_shopify_draft_order_result(gid)
    return nil if state == :error # Shopify did not answer: no link now, the checkout is untouched
    return :gone unless state == :found

    if Payments::ShopifyAdapter::DraftStatus.payable?(draft)
      @checkout_state = :link
      draft['invoiceUrl']
    elsif Payments::ShopifyAdapter::DraftStatus.paid?(draft)
      @checkout_state = :processing
      nil
    else
      @checkout_state = :unexpected_status
      report_unknown_draft_status(gid, draft)
      nil
    end
  end

  # Reported once per draft per day. The throttle only ever skips a report it has seen recorded: a cache that cannot
  # be read or written reports every time. Two views at the same moment can both report (read, then write): a duplicate
  # report is the price of never losing one when the cache fails.
  def report_unknown_draft_status(gid, draft)
    key = "locker_unknown_draft_status:#{gid}"
    return if Rails.cache.read(key)

    Rails.cache.write(key, true, expires_in: 1.day)
    report_checkout_failure(UnknownDraftStatus.new("draft order #{gid} has status #{draft['status'].inspect}"), 'serve_draft')
  end

  # The link of the open checkout's draft (a stored draft no record names is adopted first), or of a new one when it
  # has none or Shopify no longer has it. None while a payment for the rental is held for staff (#holds_paid_payment?):
  # the renter already paid, so no checkout is claimed or drafted, and the page says the payment is being processed.
  def open_checkout_link
    if holds_paid_payment?
      @checkout_state = :processing
      return nil
    end

    gid = checkout_draft_id
    if gid
      link = served_link(gid)
      return link unless link == :gone

      forget_gone_draft(gid)
    end
    create_checkout_draft
  end

  # The rental claims its open checkout (an earlier attempt's claim is reused), makes or finds the claim's draft, and
  # serves the open checkout's draft: this one when kept, another request's when it drafted the claim first. Either way
  # the link goes through the same fetch -> classify -> payable path.
  def create_checkout_draft
    ensure_can_use_draft_order
    claim, retried = claim_checkout
    draft_claimed_checkout(claim, retried) if claim && claim.provider_id.nil?
    serve_open_checkout
  end

  # The open checkout's draft, served while the rental (read again under the lock) still awaits payment from an
  # eligible renter.
  def serve_open_checkout
    gid = open_checkout_draft_id
    return no_open_checkout_link unless gid && await_payment? && renter_eligible?(lock: false)

    link = served_link(gid)
    link == :gone ? nil : link
  end

  # No link to serve: a payment for the rental held meanwhile (the draft was refused under the lock) says the payment
  # is being processed; anything else leaves the state as it is.
  def no_open_checkout_link
    @checkout_state = :processing if holds_paid_payment?
    nil
  end

  def report_checkout_failure(error, step)
    Rails.error.report(error, handled: true, severity: :error, context: { locker_rental_id: id, step: step })
  end

  # Read under the row lock by #claim_checkout and #take_draft: a rental takes a new draft only while it awaits
  # payment from an eligible renter (a cancel or a deactivation that committed meanwhile refuses it) and no payment
  # for it is held for staff (one recorded meanwhile refuses it too).
  def may_take_draft_order? = payable_by_renter? && !holds_paid_payment?

  def payable_by_renter? = await_payment? && renter_eligible?

  # A callable telling whether a payload line item is this rental's locker line, built once from the expected
  # variant (production) or title (elsewhere); nil when the rental has no locker (no draft can exist).
  def locker_line_matcher
    built = locker ? shopify_draft_order_line_items.first : nil
    return nil unless built

    if built[:variantId]
      variant = built[:variantId].to_s.split('/').last
      ->(line) { line['variant_id'].to_s == variant }
    else
      title = built[:title]
      ->(line) { line['title'].to_s == title }
    end
  end

  def line_discount(line)
    allocations = line['discount_allocations']
    if allocations.is_a?(Array)
      allocations.sum do |allocation|
        # An entry that is not a Hash, or has no amount, is malformed: the whole locker amount becomes nil
        raise ArgumentError, 'malformed discount allocation' unless allocation.is_a?(Hash) && allocation['amount'].present?

        LockerPayment.money(allocation['amount'])
      end
    else
      LockerPayment.money(line['total_discount']) || 0
    end
  end

  # Activates the rental for an applied payment inside a savepoint. A rental that cannot be made valid
  # (reviewing with no locker, ...) must not fail the webhook (Shopify would retry forever): the payment
  # is held as not_activatable and staff decide.
  def activate_for_payment(payment)
    transaction(requires_new: true) do
      assign_attributes(state: :active)
      assign_owned_until(owned_until.presence || end_of_this_semester)
      save!
    end
    payment
  rescue ActiveRecord::RecordInvalid
    reload
    payment.update!(status: 'held', hold_reason: 'not_activatable', resolved_at: nil)
    payment
  end

  # One report per malformed figure of a NEW payment, after the outermost commit, ids only.
  def report_malformed_amounts(payment, whats)
    whats = Array(whats).dup
    return if whats.empty?

    ActiveRecord.after_all_transactions_commit do
      whats.each do |what|
        Rails.error.report(
          LockerPayment::MalformedPaymentAmount.new(
            "paid locker order #{payment.shopify_order_id}: #{what} is malformed or out of range; stored as nil (rental #{id})"
          ),
          handled: true, severity: :error, context: { locker_rental_id: id, shopify_order_id: payment.shopify_order_id }
        )
      end
    end
  end

  # One report per held payment, after the outermost commit, ids only (no email, no name).
  def report_held_payment(payment)
    ActiveRecord.after_all_transactions_commit do
      Rails.error.report(
        LockerPayment::Held.new(
          "locker payment #{payment.id} (rental #{id}, user #{rented_by_id}) is held: #{payment.hold_reason}"
        ),
        handled: true, severity: :error,
        context: { locker_payment_id: payment.id, locker_rental_id: id, user_id: rented_by_id, hold_reason: payment.hold_reason }
      )
    end
  end

  # Definitions for the shopify concern. A locker draft carries the environment's operating tag and the marker that
  # names the rental ("locker_rental:<id>", Payments::ShopifyAdapter::MARKERS), which LockerRental::DraftSweep
  # reconciles by.

  def shopify_draft_order_line_items
    if Rails.env.production?
      [{ quantity: 1, variantId: locker.locker_size.shopify_gid }]
    else
      # Make a free locker, yay
      [
        {
          quantity: 1,
          title: "TEST locker on #{Rails.env} environment.",
          originalUnitPriceWithCurrency: {
            amount: '0',
            currencyCode: 'CAD'
          }
        }
      ]
    end
  end

  # name of the metafield key stored on shopify side
  # This is constant per model, do not change at all please.
  def self.shopify_draft_order_key_name
    'locker'
  end
end
