# frozen_string_literal: true

class Order < ApplicationRecord
  include DisplayUser
  # The status shown on the orders page, and the name of the matching order_statuses row.
  STATUS_NAMES = { "in_progress" => "In progress", "completed" => "Completed" }.freeze
  # Shown for a cancelled order (cancelled_at); no order_statuses row, the status column stays completed.
  CANCELLED_NAME = "Cancelled"
  # The order-row lock shared by checkout and every cart change.
  CART_LOCK_MODE = User::GUARD_LOCK_MODE
  before_save :set_order_status

  belongs_to :user, optional: true
  display_user_for :user
  # The order_statuses row matching `status`, still written next to it (set_order_status) so that code reading
  # order_status_id sees the same status.
  belongs_to :order_status, optional: true
  # The admin who cancelled the order (see cancel!), nil while it stands.
  belongs_to :cancelled_by, class_name: "User", optional: true
  # in_progress (an open cart; a new order starts so, the column default) or completed (checked out). The
  # predicates and the scope below also read order_status_id: see completed?.
  enum :status, { in_progress: "in_progress", completed: "completed" }, validate: true, scopes: false,
                                                                         instance_methods: false

  has_many :order_items, dependent: :destroy
  has_many :proficient_projects, through: :order_items
  # Money rows are never removed with the order: an order that has any cannot be destroyed (cancel! it).
  has_many :cc_moneys, dependent: :restrict_with_error

  # Completed when either column says so. Code from before the status column (an old container still running
  # after the migration, or a code rollback) completes an order by writing only order_status_id; such an order is
  # never served as an open cart or checked out again. Reads order_status first, so a list that preloads it
  # makes no query per order.
  def completed? = order_status&.name == STATUS_NAMES["completed"] || status == "completed"

  def in_progress? = !completed?

  scope :completed, lambda {
    where(status: "completed").or(where(order_status_id: OrderStatus.where(name: STATUS_NAMES["completed"]).select(:id)))
  }

  # An order that has not been cancelled.
  scope :standing, -> { where(cancelled_at: nil) }

  def cancelled? = cancelled_at.present?

  # A placed order that has not been cancelled yet.
  def cancellable? = completed? && !cancelled?

  # Only an admin may cancel an order.
  def cancellable_by?(user) = user.admin?

  # The orders page label: "Cancelled" for a cancelled order, "Completed" for an order either column says is
  # completed (see completed?), else the name of its status.
  def status_name
    return CANCELLED_NAME if cancelled?

    completed? ? STATUS_NAMES["completed"] : STATUS_NAMES[status]
  end

  # Cancels a completed order for the admin `by`, in its own transaction (wallet lock first, then the order row, the
  # house lock order). Nothing is deleted: the order, its items and its CC money rows stay, the order records
  # when and by whom, and each CC debit the order made is given back with a new positive row (the rows
  # written at checkout are never edited), so the user's balance is what it was before checkout. Items of a
  # cancelled order no longer give access to their projects. Returns :cancelled, :already_cancelled (a second
  # cancel changes and refunds nothing) or :not_completed (an open cart has nothing to cancel).
  def cancel!(by:)
    self.class.own_transaction("Order#cancel!") do
      # An order whose user is gone (orders.user_id is nullable) has no wallet row to lock.
      CcMoney.lock_wallet!(user) if user
      lock!(CART_LOCK_MODE) # reloads: everything below reads the locked row
      next :already_cancelled if cancelled?
      next :not_completed unless completed?

      refund_debits!
      update!(cancelled_at: Time.current, cancelled_by: by)
      :cancelled
    end
  end

  # The orders whose order_statuses row names another status than `status`, or none (none while every write
  # goes through set_order_status). Read by `rake orders:status_check`.
  def self.status_mismatched
    agreeing = STATUS_NAMES.map do |status, name|
      left_joins(:order_status).where(status: status, order_statuses: { name: name })
    end
    left_joins(:order_status).where.not(id: agreeing.reduce(:or).select(:id))
  end

  # Settles, towards completed only, each mismatched order that either column says is completed: sets status to
  # completed and order_status_id to the Completed row, recording first, for each, the id and both old values in
  # archive.order_status_settlements. Never reopens an order; any other mismatch (in_progress with no row) is left
  # as it is. Returns the settled [id, old status, old order_status_id]; a second run settles nothing.
  def self.settle_mismatched_statuses!
    transaction do
      settled = status_mismatched.merge(completed).order(:id).lock("FOR UPDATE OF orders")
                                 .pluck(:id, :status, :order_status_id)
      settled.each { |row| record_settlement(*row) }
      completed_row_id = OrderStatus.find_by!(name: STATUS_NAMES["completed"]).id
      where(id: settled.map(&:first)).update_all(status: "completed", order_status_id: completed_row_id)
      settled
    end
  end

  def self.record_settlement(id, old_status, old_order_status_id)
    connection.execute(sanitize_sql_array([
      "INSERT INTO archive.order_status_settlements (order_id, previous_status, previous_order_status_id, new_status) " \
      "VALUES (?, ?, ?, 'completed')",
      id, old_status, old_order_status_id
    ]))
  end
  private_class_method :record_settlement

  # What each cart item's validation and charge read: loaded once for the whole cart.
  CART_ITEM_PRELOADS = [:proficient_project, { files_attachments: :blob }].freeze

  # The cart's items with their associations preloaded (no per-item queries).
  def cart_items
    return order_items.to_a if new_record?

    ActiveRecord::Associations::Preloader.new(records: [self], associations: { order_items: CART_ITEM_PRELOADS }).call
    order_items.to_a
  end

  # THE pricing of a cart, the one definition behind the cart display, the checkout pre-check
  # and the charge: [[item, OrderItem#charge], ...]. A nil charge is an item that can no longer
  # be bought (shown as needing removal).
  def priced_items(items = cart_items)
    items.map { |item| [item, item.charge] }
  end

  # The total of priced items, or nil while any item needs removal (never counted as 0).
  def self.total_of(priced)
    priced.all? { |_, charge| charge } ? priced.sum { |_, charge| charge } : nil
  end

  # THE order subtotal, in one place: an in-progress cart is priced live (what it would cost
  # now); any other order shows the subtotal checkout stored, the amount actually charged,
  # and is never re-priced (orders.subtotal is written only by checkout!).
  def subtotal
    in_progress? ? self.class.total_of(priced_items) : self[:subtotal]
  end

  # [priced lines, total] for checkout, or nil when an item needs removal (the cart is refused).
  def checkout_lines
    priced = priced_items
    total = self.class.total_of(priced)
    total && [priced, total]
  end

  # The cart is no longer in progress (checked out meanwhile): its items cannot change. Carries
  # the order as found under the lock.
  class CartClosed < StandardError
    attr_reader :order

    def initialize(order = nil)
      @order = order
      super("order #{order&.id.inspect} is no longer in progress")
    end
  end

  # THE way to change a cart's items (add, re-quantify, remove; OrderItemsController). Its own
  # transaction: bounds lock waits, locks the order row with CART_LOCK_MODE, the lock checkout!
  # takes (an order_items INSERT/DELETE alone only takes KEY SHARE on the order, which a checkout
  # does not block), and re-checks under it that the order is still in progress, else raises
  # CartClosed (nothing written). Yields the locked order. A new (unsaved) cart has no row to
  # lock and cannot be checked out concurrently: it is yielded as is.
  def change_items!
    return yield(self) if new_record?

    self.class.own_transaction("Order#change_items!") do
      cart = self.class.lock(CART_LOCK_MODE).find(id)
      raise CartClosed.new(cart) unless cart.in_progress?

      yield cart
    end
  end

  # Cart checkout (OrdersController#create). Its own top-level transaction
  # (own_transaction, lock waits bounded): completes `order` for `user` and debits one CcMoney row per item through
  # CcMoney.debit_all! (one balance check for the order total, one wallet refresh). Lock order
  # (house rule): the wallet (user row) first, then the
  # order row, FOR NO KEY UPDATE, the same lock every cart change takes (change_items!), with the
  # status re-checked under it. Returns [outcome, order, kit_project_ids]:
  #   :completed          completed and paid now
  #   :already_completed  a concurrent submit of the same cart completed it (nothing debited)
  #   :invalid_items      an item can no longer be bought (checkout_lines nil): nothing written
  #   :invalid            the order did not save (nothing written)
  # Raises CcMoney::InsufficientBalance (or CcMoney::InvalidAmount for a negative price
  # snapshot) with everything rolled back. Kit mails are NOT sent here: the caller sends them
  # after the commit, for the returned kit_project_ids. A cart with no items (a new,
  # unsaved order included) is refused as :empty and nothing is written.
  def self.checkout!(order, user)
    own_transaction("Order.checkout!") do
      payer = CcMoney.lock_wallet!(user) # the user row first (house lock order)
      order = lock(CART_LOCK_MODE).find(order.id) if order.persisted?
      blocker = checkout_blocker(order)
      next [blocker, order, []] if blocker

      lines, total = order.checkout_lines # the one preload + validation, under the lock
      next [:invalid_items, order, []] if lines.nil?

      order.user = payer
      order[:subtotal] = total # the only writer of orders.subtotal: the amount charged
      order.total = total
      order.status = :completed
      next [:invalid, order, []] unless order.save

      debit_checkout!(payer, order, lines)
      [:completed, order, create_project_kits!(order, lines.map(&:first))]
    end
  end

  # One debit row per checkout line, for the line's amount and project.
  def self.debit_checkout!(payer, order, lines)
    CcMoney.debit_all!(payer, lines.map do |item, amount|
      [amount, { order: order, proficient_project: item.proficient_project }]
    end)
  end
  private_class_method :debit_checkout!

  # An undelivered kit for each item whose project has one; returns those projects' ids.
  def self.create_project_kits!(order, items)
    items.select { |item| item.proficient_project.has_project_kit? }.map do |item|
      ProjectKit.create!(user_id: order.user_id, proficient_project_id: item.proficient_project_id, delivered: false)
      item.proficient_project_id
    end
  end
  private_class_method :create_project_kits!

  # Why a (locked) cart cannot be checked out, or nil: :already_completed (a concurrent submit of
  # the same cart completed it) or :empty (nothing to buy).
  def self.checkout_blocker(order)
    return :already_completed if order.completed?

    :empty if order.cart_items.empty?
  end
  private_class_method :checkout_blocker

  private

  # One positive row for each debit row of the order, for the same user and project.
  def refund_debits!
    cc_moneys.where(cc: ...0).find_each do |debit|
      CcMoney.create!(user_id: debit.user_id, proficient_project_id: debit.proficient_project_id, order: self, cc: -debit.cc)
    end
  end

  # The one writer of order_status_id: a new order, or a save that changes the status, gets the order_statuses
  # row of its status (looked up only when the row in hand is another). A save that leaves the status alone
  # leaves order_status_id alone. Runs after validation, so the status is one of the two.
  def set_order_status
    return unless new_record? || will_save_change_to_status?

    name = STATUS_NAMES.fetch(status)
    self.order_status = OrderStatus.find_by(name: name) unless order_status&.name == name
  end
end
