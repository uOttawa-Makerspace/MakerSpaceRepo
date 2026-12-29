class JobOrder < ApplicationRecord
  include DisplayUser
  include Ownable
  include PrefixedFileNames
  include SniffedUploadValidation
  include ShopifyConcern

  belongs_to :user, optional: true
  display_user_for :user
  belongs_to :job_type, optional: true
  belongs_to :job_service_group, optional: true
  # Oldest first, by id: THE order of a job order's statuses (see #latest_status; the history views read it too).
  has_many :job_order_statuses, -> { order(:id) }, dependent: :destroy, inverse_of: :job_order
  # The newest status row, for lists: preloaded for a whole page of orders in one query that reads only that row per
  # order (no status history loaded). Read it through #latest_status.
  has_one :latest_job_order_status, -> { where(LATEST_STATUS_ROW_SQL) }, class_name: "JobOrderStatus", inverse_of: false
  has_and_belongs_to_many :job_services
  has_many :chat_messages, dependent: :destroy
  belongs_to :assigned_staff, class_name: "User", optional: true

  # Both in the order they were added: the order's pages, invoice and quote mail list them as loaded, and an edited row
  # must not move in them.
  has_many :job_tasks, -> { order(:id) }, dependent: :destroy, inverse_of: :job_order
  has_many :job_quote_line_items, -> { order(:id) }, dependent: :destroy, inverse_of: :job_order

  validate :assigned_staff_must_be_staff, if: :will_save_change_to_assigned_staff_id?

  scope :not_deleted, -> { where(is_deleted: false) }

  # Orders that are not deleted and whose latest status (the one rule, LATEST_STATUS_ID_SQL) exists and is not
  # Draft. An order without a status is NULL <> id: excluded. JobStatus.draft raises JobStatus::Missing when Draft
  # is not seeded.
  scope :without_drafts, -> { not_deleted.where("#{LATEST_STATUS_ID_SQL} <> ?", JobStatus.draft.id) }

  # Submitted orders still under way: past Draft, and neither Picked-Up nor Declined yet.
  scope :unfinished, -> {
    without_drafts.where("#{LATEST_STATUS_ID_SQL} NOT IN (?)", [JobStatus.picked_up.id, JobStatus.declined.id])
  }
  scope :newest_first, -> { order(id: :desc) }

  # emailed approve / pay links. Purpose-scoped (generates_token_for),
  # bound to the order and its owner, valid for 14 days. The approval link is
  # also bound to the latest "Waiting for User Approval" status row: a re-quote
  # retires older links, a reminder does not, and once the order moves on the
  # link is spent.
  MAGIC_LINK_TTL = 14.days

  generates_token_for :approval, expires_in: MAGIC_LINK_TTL do
    [user_id, approval_status_marker]
  end

  generates_token_for :pay, expires_in: MAGIC_LINK_TTL do
    user_id
  end

  def approval_token
    generate_token_for(:approval)
  end

  def pay_token
    generate_token_for(:pay)
  end

  # The (not soft-deleted) order a live approval / pay token was issued for,
  # else nil. Only an order with an owner has live links: the owner is the one
  # the link acts for (the approval's actor, and the actor when /pay sends the
  # order back to staff).
  def self.from_approval_token(token)
    not_deleted.where.not(user_id: nil).find_by_token_for(:approval, token)
  end

  def self.from_pay_token(token)
    not_deleted.where.not(user_id: nil).find_by_token_for(:pay, token)
  end

  # The outcome of a locked operation on an order (#transition!, #apply_owner_change!, #checkout_link,
  # #soft_delete!, #retire_stale_draft!): ok?, or refused with a reason. Nothing is committed on a refusal.
  #   :wrong_state         the order is not in one of `from` (or, for an owner change, money was taken)
  #   :not_requested       (status changes from the controller) the request did not ask for a change
  #   :link_spent          the emailed approve link was retired (re-quote / owner change) before the lock
  #   :draft_not_voidable  the Shopify draft could not be settled (StaleDraftOrderError; any Shopify error)
  #   :invalid_status_row  the status row did not validate or could not be written (no actor)
  #   :change_invalid      the caller's own writes did not validate; `error.message` holds the messages
  #   :order_missing       the order was deleted (hard, or soft) before the lock
  #   :service_price_missing a task has a service line with no price (see #service_price_missing_error); `error`
  #                        names the tasks
  #   :busy                a lock wait in the operation timed out (the order's row or a row the work locks);
  #                        nothing was changed, retry
  #   :not_deletable       (soft_delete! only) the actor may not delete an order in this status
  #   :deadlock            the database chose this operation as the deadlock victim (anywhere in it); nothing was
  #                        changed in the database, retry
  # `status` is the order's latest status as read under the lock (nil when the lock was not had), so a caller
  # decides "already paid" from what the operation saw, not from a later re-read. `value` is what a successful
  # operation returns (the invoice url, whether the order was sent back, the draft outcome).
  # `error` is the exception behind a refusal made from one (reported and logged once, by JobOrder#refuse_from).
  class TransitionResult < Data.define(:reason, :error, :status, :value)
    # The reasons that have their own message when the order's work could not be committed
    # (job_orders.alerts.status_change.<reason>).
    REASONS_WITH_MESSAGE = %i[draft_not_voidable invalid_status_row order_missing busy].freeze
    # A status change also says when the order is not in a state that allows it, when the emailed link was
    # retired, when the request asked for nothing, and which service prices are missing. Any other reason falls
    # back to the unexpected-error text, which quotes the request's reference.
    STATUS_CHANGE_REASONS = (REASONS_WITH_MESSAGE + %i[wrong_state link_spent not_requested service_price_missing]).freeze
    # A deadlock is shown as the same "try again" as a busy row.
    MESSAGE_REASON = { deadlock: :busy }.freeze
    GENERIC_MESSAGE = "errors.generic.unexpected"
    # The reasons a delete can be refused for (job_orders.alerts.delete_refused.<reason>).
    DELETE_REASONS = %i[draft_not_voidable order_missing busy not_deletable].freeze

    def self.done(value = nil) = new(reason: nil, error: nil, status: nil, value: value)
    def self.refused(reason, error = nil) = new(reason: reason, error: error, status: nil, value: nil)
    def ok? = reason.nil?

    # The values the refusal's message names (the tasks of :service_price_missing); none for any other reason.
    def message_args
      error.is_a?(ServicePriceMissing) ? { tasks: error.task_titles.to_sentence } : {}
    end

    # `scope` holds a message per reason in `reasons`; any other reason gets `fallback`.
    def message_key(scope = "job_orders.alerts.status_change", reasons: STATUS_CHANGE_REASONS, fallback: GENERIC_MESSAGE)
      key = MESSAGE_REASON.fetch(reason, reason)
      reasons.include?(key) ? "#{scope}.#{key}" : fallback
    end
  end

  # A quote or a payment link was asked for while a task's service line has no price. Carries the tasks' titles.
  class ServicePriceMissing < StandardError
    attr_reader :task_titles

    def initialize(task_titles)
      @task_titles = task_titles
      super("service price missing for: #{task_titles.join(', ')}")
    end
  end

  # The order row to lock is gone (see #lock_row!); its cause is the RecordNotFound.
  class OrderMissing < StandardError
    def initialize
      super("job order row is gone")
    end
  end

  # The status row could not be written (it did not validate, or the database rejected it).
  class StatusRowInvalid < StandardError
    def initialize(error)
      super("#{error.class}: #{error.message}")
    end
  end

  # The destination of an order that is being deleted: not a status, but it has its own row in the draft rule
  # (.draft_settlement): an unpaid order's draft is deleted, a paid one's COMPLETED draft (the payment record) is kept.
  DELETED = :deleted

  # one status transition, with one failure contract: it always returns a TransitionResult, and every
  # refusal is a result, never an exception, with nothing committed (#locked_operation). The caller never wraps it
  # in a transaction. The latest status is read under the row lock, so a transition cannot interleave with a
  # re-quote or an owner change. `approval_token` (an emailed approve link) is re-checked under the lock as well.
  # The optional block holds the writes that must be atomic with the transition (a quote's prices): it runs under
  # the lock after the source state is checked and before the status row is written; its validation failures are
  # :change_invalid. The destination's draft rule (#enter_status!) runs in the same transaction, so a refusal undoes
  # everything: the block's writes, the status row, the draft id.
  # `expected_status_row_id` (optional) is the id of the status row the caller's form was rendered from; a form
  # submitted twice, or from a page that has since moved on, is refused as :wrong_state once the newest row differs.
  def transition!(from:, to:, actor:, approval_token: nil, expected_status_row_id: nil, &changes)
    label = "transition! #{Array.wrap(from).map { |s| s&.name }} -> #{to&.name}"
    locked_operation(label) do |latest|
      refusal = transition_refusal(latest, from, approval_token, expected_status_row_id)
      next refusal if refusal

      apply_change(&changes) if changes
      require_priced_services!(to)
      enter_status!(to, from: latest, actor: actor)
      TransitionResult.done
    end
  end

  # Being processed -> Completed, and, for an order whose total is $0, straight on to Paid, as
  # one locked operation: both status rows (and the draft settlement of the payment step) are written in the one
  # transaction, so a refusal at either step leaves the order in Being processed with nothing written. The same
  # rules as #transition! apply (source state, priced services, the draft rule). The total is read under the lock.
  # The result's value is :paid or :completed, the status the order ended in. Mail is the caller's, after the commit.
  def complete!(by:)
    locked_operation("complete!") do |latest|
      refusal = transition_refusal(latest, JobStatus.being_processed, nil, nil)
      next refusal if refusal

      require_priced_services!(JobStatus.completed)
      enter_status!(JobStatus.completed, from: latest, actor: by)
      next TransitionResult.done(:completed) unless total_price.zero?

      enter_status!(JobStatus.paid, from: JobStatus.completed, actor: by)
      TransitionResult.done(:paid)
    end
  end

  # The statuses that put the quote in front of the customer (sent, reminded, approved) or lead to its payment
  # link (Completed): an order may only enter them with every service line priced.
  def self.priced_quote_status?(status)
    [JobStatus.user_approval, JobStatus.sent_reminder, JobStatus.waiting_processed, JobStatus.completed].include?(status)
  end

  # The error that refuses to quote or bill the order: a task has a service line (a job service) but no
  # service price. A price of 0 is a price (a free service); only a missing one (blank)
  # is refused. nil when every service line is priced. The amounts are never changed.
  def service_price_missing_error(snapshot = quote_snapshot)
    tasks = snapshot.tasks.select(&:service_price_missing?)
    ServicePriceMissing.new(tasks.map { |task| task.title.presence || "##{task.id}" }) if tasks.any?
  end

  # True while the order waits on its owner: a quote to answer (also after a reminder) or a completed order to pay.
  def awaiting_owner_input?
    [JobStatus.user_approval, JobStatus.sent_reminder, JobStatus.completed].include?(latest_status&.job_status)
  end

  # Who may open the order and use its chat: its owner, staff and admins.
  def accessible_by?(user)
    owned_or_staffed_by?(user)
  end

  # Posts +text+ to the order's chat as +sender+ and, when it was saved, emails the other participants. Call it after
  # the transaction that caused the message has committed. Returns the message (check #persisted?).
  def post_chat_message(text, sender)
    chat_messages.create(message: text, sender: sender).tap { |message| message.notify_participants if message.persisted? }
  end

  # once money has been taken the quote is final. Nothing on the customer or quoting side may change the
  # order, re-quote it or decline it; changes after payment go through staff by hand.
  # (A missing status (nil: an order without a status row) never matches: that is real data, so the predicates say
  # false for nil explicitly. A missing status ROW still raises JobStatus::Missing, see the policy in JobStatus.)
  def self.money_taken_status?(status)
    return false if status.nil?

    [JobStatus.paid, JobStatus.picked_up].include?(status)
  end

  # Every status a quote may be issued or declined from (all but the paid ones).
  def self.quotable_statuses
    [JobStatus.draft, JobStatus.staff_approval, JobStatus.user_approval, JobStatus.sent_reminder,
     JobStatus.waiting_processed, JobStatus.being_processed, JobStatus.completed, JobStatus.declined]
  end

  # Every status an order may be declined from: the quotable ones, except an order that is already declined.
  def self.declinable_statuses
    quotable_statuses - [JobStatus.declined]
  end

  # The approve link is bound to the latest quote boundary: the newest "Waiting for User Approval" row (a re-quote
  # retires older links) or "Waiting for Staff Approval" row (an order sent back for a new quote, retires
  # the link of the quote it replaced). A reminder moves neither, so it keeps the link.
  def approval_status_marker
    job_order_statuses.where(job_status: [JobStatus.user_approval, JobStatus.staff_approval]).maximum(:id)
  end

  # Statuses in which the order carries a staff quote the customer may approve or pay.
  def self.quoted_status?(status)
    return false if status.nil? # see .money_taken_status?

    [JobStatus.user_approval, JobStatus.sent_reminder, JobStatus.waiting_processed, JobStatus.being_processed,
     JobStatus.completed].include?(status)
  end

  # The caller's own writes did not validate (a task, an option, a custom service, a quote price) or a destroy was
  # aborted. Carries the record's messages. Nothing was committed.
  class ChangeInvalid < StandardError
    def initialize(error)
      messages = error.record&.errors&.full_messages.presence
      super(messages ? messages.to_sentence : error.message)
    end
  end

  # the one way the order's tasks, task options, files, services and wizard
  # comments are changed from the customer side (JobTasksController; an admin using the same wizard goes through it
  # too). The block makes the change. Under the row lock (#locked_operation, the one lock of #transition! and
  # #checkout_link too), by the status read under that lock:
  # - PAID, PICKED_UP: refused as :wrong_state, before the block runs.
  # - DRAFT, STAFF_APPROVAL, DECLINED: the change is applied; the status is unchanged.
  # - a quoted status: the change is applied and, only when it changed what is billed (#quote_fingerprint) or what
  #   is made (#work_fingerprint), the order goes back to staff in the same transaction (#enter_status!, which
  #   voids the Shopify draft, failing closed) and staff are mailed after the commit. A save without changes, a
  #   blank task (no type, service, files or options: it bills nothing) and comments (posted by the caller after the
  #   commit) change neither, so they do not send the order back.
  # Returns a TransitionResult whose value is true when the order was sent back to staff.
  def apply_owner_change!(actor:, &changes)
    result = locked_operation("apply_owner_change!") do |status|
      next TransitionResult.refused(:wrong_state) if self.class.money_taken_status?(status)

      quoted = self.class.quoted_status?(status)
      before = change_fingerprints if quoted
      apply_change(&changes)
      next TransitionResult.done(false) unless quoted

      @quote_snapshot = nil # the block changed the rows the snapshot was loaded from
      next TransitionResult.done(false) if change_fingerprints == before

      enter_status!(JobStatus.staff_approval, from: status, actor: actor, reason: "owner_change")
      TransitionResult.done(true)
    end
    JobOrderMailer.send_job_requote_needed(id, "owner_change").deliver_later if result.ok? && result.value
    result
  end

  # The tasks that still lack a job type or a required service, in creation order. Pass tasks already loaded with
  # their job types and service groups to reuse them; by default they are loaded here.
  def tasks_missing_information(tasks = job_tasks.reorder(:created_at, :id).includes(job_type: :job_service_groups))
    tasks.select(&:missing_information?)
  end

  # The tasks as the staff quote form lists them, in creation order (as on the rest of the order page), with the job
  # type, service and group, quote and options (in the order they were added) each card reads loaded together.
  def tasks_for_quote
    job_tasks.reorder(:created_at, :id)
             .includes(:job_type, :job_task_quote, { job_service: :job_service_group }, { job_task_options: :job_option }).to_a
  end

  # The price quoted for each task option, by [task id, job option id], in one query.
  def quoted_option_prices
    JobTaskQuoteOption.joins(:job_task_quote).where(job_task_quotes: { job_task_id: job_tasks.select(:id) })
                      .pluck("job_task_quotes.job_task_id", :job_option_id, :price)
                      .to_h { |task_id, option_id, price| [[task_id, option_id], price] }
  end

  # Digest of what the order's tasks ask to be made, read fresh: per non-blank task (id order) its job type, service
  # (and the service's name: a custom service can be renamed), options with their files, and its user and staff
  # files. A blank task (no type, service, options or files) is left out: it neither bills nor asks for anything.
  def work_fingerprint
    tasks = job_tasks.reorder(:id).includes({ job_task_options: :option_file_attachment },
                                            :user_files_attachments, :staff_files_attachments).to_a
    service_names = JobService.where(id: tasks.filter_map(&:job_service_id)).pluck(:id, :name).to_h
    rows = tasks.filter_map { |task| task.work_fingerprint_row(service_names) }
    Digest::SHA256.hexdigest(rows.to_json)
  end

  has_many_attached :user_files
  validates :user_files,
            file_content_type: {
              allow: %w[
                application/pdf
                image/svg+xml
                text/html
                model/stl
                application/vnd.ms-pki.stl
                application/octet-stream
                text/plain
                model/x.stl-binary
                model/x.stl-binary
                text/x.gcode
                image/vnd.dxf
                image/x-dxf
                model/x.stl-ascii
                image/png
                image/jpeg
                image/webp
              ],
              if: -> { user_files.attached? }
            }

  has_many_attached :staff_files
  validates_sniffed_upload :user_files, :staff_files, max_size: DOCUMENT_MAX_SIZE
  validates :staff_files,
            file_content_type: {
              allow: %w[
                application/pdf
                image/svg+xml
                text/html
                model/stl
                application/vnd.ms-pki.stl
                application/octet-stream
                text/plain
                model/x.stl-binary
                model/x.stl-binary
                text/x.gcode
                image/vnd.dxf
                image/x-dxf
                model/x.stl-ascii
                image/png
                image/jpeg
                image/webp
              ],
              if: -> { staff_files.attached? }
            }

  # Prefixes the stored names of this order's files, and of its tasks' files, with the order id. Called by the
  # actions that attach files, inside the transaction of the save, so a failed rename keeps nothing. The tasks, their
  # options and all their files are read in a fixed number of queries, however many tasks the order has.
  def prefix_file_names
    prefix_blob_names(%i[user_files_attachments staff_files_attachments], "#{id}_")
    job_tasks.includes(*JobTask::FILE_ASSOCIATIONS).each(&:prefix_file_names)
  end

  # Saves a new order and prefixes the stored names of its files in one transaction: a failed rename leaves no
  # order behind. Returns false, with the errors on the order, when the order itself is invalid.
  def save_with_prefixed_file_names
    transaction do
      raise ActiveRecord::Rollback unless save

      prefix_file_names
      true
    end || false
  end

  # Every stored file of this order: its own files, its tasks' client and staff files, and its task options' files.
  def file_attachments
    task_ids = job_tasks.select(:id)
    ActiveStorage::Attachment.where(record: self)
                             .or(ActiveStorage::Attachment.where(record_type: "JobTask", record_id: task_ids))
                             .or(ActiveStorage::Attachment.where(record_type: "JobTaskOption",
                                                                 record_id: JobTaskOption.where(job_task_id: task_ids).select(:id)))
  end

  # The statuses in which the owner may still change (and delete) the order: before it is quoted.
  def self.editable_status?(status)
    return false if status.nil? # see .money_taken_status?

    [JobStatus.draft, JobStatus.staff_approval].include?(status)
  end

  # Whether `user` is the order's owner and `status` is still one the owner may change (before it is quoted).
  def editable_by_owner?(user, status)
    self.class.editable_status?(status) && owned_by?(user)
  end

  # Who may delete this order in `status` (what the order page offers, enforced by #soft_delete!): an admin in any
  # status, the order's owner only while it is editable, nobody else.
  def deletable_by?(user, status)
    user.admin? || editable_by_owner?(user, status)
  end

  # Whether `user` may create, change and delete this order's tasks: the order's owner or an admin.
  def tasks_managed_by?(user)
    owned_or_administered_by?(user)
  end

  # DISPLAY ONLY: drives the order page's buttons from #latest_status (preloaded, possibly stale). It gates no write:
  # every task change goes through #apply_owner_change!, which refuses by the status read under the row lock.
  # Whether the order page offers `user` the wizard's Edit / Delete task / Add task buttons: the owner while the
  # order is not yet quoted, an admin until it is paid (#apply_owner_change! refuses a paid order either way).
  def task_edits_offered_to?(user)
    status = latest_status&.job_status
    return !self.class.money_taken_status?(status) if user.admin?

    editable_by_owner?(user, status)
  end

  # Invoice URL of the Shopify draft order, creating (or re-creating) the draft when needed. Returns nil when no
  # link can be served right now: Shopify cannot be reached (non-200 / error payload; the stored id is then left
  # untouched), the order is no longer COMPLETED, or the order was just sent back to staff (below).
  # a stored id that Shopify says no longer exists (200, `draftOrder: null`) is dropped and a fresh draft
  # is created. Kept in JobOrder (not the shared concern) so locker rentals/memberships keep their behaviour: a
  # cancelled locker must never self-heal into a fresh payable invoice.
  # a stored draft is served only while it is current (#draft_order_current?). Otherwise:
  # - legacy draft (stored before fingerprints existed, fingerprint NULL): nothing says whether it is stale, so it
  #   is replaced once by a draft built from the current line items, which are the ones the pay page shows. The
  #   delete fails closed: if Shopify will not delete it (e.g. already paid there) nothing is served.
  # - fingerprint mismatch: the quote changed after the draft was made without a re-quote or an owner change
  #   (both void the draft themselves), so the customer never approved the current items. Neither the old nor a
  #   new draft is served: the order goes back to staff (#enter_status!, reason "invoice_mismatch") and
  #   staff are mailed after the commit. If the draft cannot be deleted nothing changes and nothing is served.
  # A current draft is served without a lock (one fetch). Anything else is re-decided under the row lock: the lock
  # reloads the row (dropping the snapshots), then the status, the probe, the fingerprint check and any create read
  # fresh data; the Shopify calls on that path run inside the lock.
  # Returns a TransitionResult whose value is the invoice url or nil (see above); a refusal (Shopify unreachable,
  # busy row, order deleted, the send-back's status row not written) has already been reported by #refuse_from.
  # `status` is the caller's fresh #current_status (the default: read now), so the fast path does not read it again.
  def checkout_link(status = current_status)
    service_price_refusal || serve_checkout_link(status)
  end

  # A refusal (nothing is created or served) while a task's service line has no price; nil otherwise.
  def service_price_refusal
    missing = service_price_missing_error
    TransitionResult.refused(:service_price_missing, missing) if missing
  end

  def serve_checkout_link(status)
    current_draft_link(status) || locked_checkout_link
  rescue StaleDraftOrderError => e # the fast path's fetch (the locked path maps its own)
    refuse_from(e, :draft_not_voidable, "checkout_link")
  end

  # Lock-free fast path (the status is read fresh, #current_status: the cached #latest_status could serve an
  # invoice for a status that changed on another connection): a COMPLETED order whose stored draft is current (read without a lock) is served by one
  # fetch. A race with a change that voids the draft is safe: the void deletes it on Shopify, the fetch then finds
  # nothing and falls through to the locked path. The narrow window is a staff transition still in flight: it
  # has not yet deleted the draft, so this one fetch can still serve the link. Accepted (security review): that
  # transaction deletes the draft fail closed, so the link is dead as soon as the transition commits and a
  # refused transition leaves the order, and so the link, as it was.
  # nil when the locked path has to decide.
  def current_draft_link(status)
    return unless status == JobStatus.completed && draft_order_current?

    state, url = shopify_fail_closed { probe_draft_order }
    case state
    when :found then TransitionResult.done(url)
    when :error then TransitionResult.done(nil)
    end # no draft found: nil, so the locked path decides
  end

  # mismatch, legacy draft, or no (live) draft: re-decide everything under the row lock
  def locked_checkout_link
    result = locked_operation("checkout_link") { |status| checkout_link_under_lock(status) }
    return result unless result.ok?

    url, sent_back = result.value
    JobOrderMailer.send_job_requote_needed(id, "invoice_mismatch").deliver_later if sent_back
    result.with(value: url)
  end
  private :service_price_refusal, :serve_checkout_link, :current_draft_link, :locked_checkout_link

  # The one staleness rule: the stored draft is current only when its fingerprint equals the fingerprint
  # of the order's quote now. A draft without a fingerprint (legacy) is never current.
  def draft_order_current?
    shopify_draft_order_fingerprint.present? && shopify_draft_order_fingerprint == quote_fingerprint
  end

  # Canonical digest of what the order bills: one [task id, component, amount] triple per money component,
  #   service fee   [task id, "service", amount]
  #   parts fee     [task id, "parts", price x quantity]       (only when both are positive, as on the draft)
  #   option fee    [task id, "option:<job_option id>", amount]
  #   line item     [0, "line_item:<job_quote_line_item id>", amount]
  # amounts as 2-decimal strings, the triples sorted as a whole (task id, component, amount): a total order, so
  # two components that tie on (task id, component), e.g. two quote options on one task with the same job_option_id
  # (no unique index prevents it), are interchangeable and load order cannot change the digest. Display titles (task titles, option names) are
  # not part of it, so renaming a JobOption does not change it, and row order from the database does not matter.
  def quote_fingerprint(snapshot = quote_snapshot)
    components = quote_lines(snapshot).map { |line| [*line[:key], self.class.money_string(line[:amount])] }
    components += snapshot.line_items.map { |li| [0, "line_item:#{li.id}", self.class.money_string(li.price)] }
    Digest::SHA256.hexdigest(components.sort.to_json)
  end

  def self.money_string(amount)
    format("%.2f", BigDecimal((amount || 0).to_s).round(2))
  end

  # Everything the quote is made of, loaded once per request and ordered by id: the tasks with their quotes, and the
  # order's line items. ONE snapshot is read by #total_price, #quote_fingerprint and the draft's line items, so they
  # cannot disagree within a request. The quote options are only needed by the readers that add up or list the
  # amounts, and the options' names (JobOption) only for the draft's line titles, so each is preloaded onto the same
  # rows when those readers run (#preload_quote_options, #preload_option_names), not for readers that never use
  # them (the price check). reload (and so lock!) drops it.
  QuoteSnapshot = Data.define(:tasks, :line_items)

  def quote_snapshot
    @quote_snapshot ||= QuoteSnapshot.new(
      tasks: job_tasks.includes(:job_task_quote).reorder(:id).to_a,
      line_items: job_quote_line_items.reorder(:id).to_a
    )
  end

  def reload(*)
    @quote_snapshot = nil
    super
  end

  class StaleDraftOrderError < StandardError; end

  # The gid-level draft deletion (JobOrder::DraftDeletion) is for JobOrder and JobOrder::DraftSweep only.
  private_constant :DraftDeletion

  # The one place a Shopify draft that could not be settled is raised (fail closed).
  def self.stale_draft!(message, user_errors = [])
    detail = Payments::ShopifyAdapter::DraftOrders.describe_user_errors(user_errors) if user_errors.any?
    raise StaleDraftOrderError, [message, detail].compact.join(": ")
  end

  def self.not_deleted_by_shopify!(user_errors)
    stale_draft!("Shopify did not delete the draft order", user_errors)
  end

  # Shopify's DraftOrderStatus: OPEN and INVOICE_SENT drafts are unpaid and payable (the invoice link works);
  # COMPLETED is paid (it became an order). Every place that decides whether a draft is paid or payable asks here.
  PAYABLE_DRAFT_STATUSES = Payments::ShopifyAdapter::DraftStatus::PAYABLE
  PAID_DRAFT_STATUS = Payments::ShopifyAdapter::DraftStatus::PAID

  def self.draft_paid?(draft) = Payments::ShopifyAdapter::DraftStatus.paid?(draft)

  # Whether this order's stored Shopify draft `gid` is the invoice the database backs: the order is live, waiting for
  # payment (COMPLETED) and its stored shopify_draft_order_id is this draft. An order without a status (nil id) never
  # matches. `status_id` is the latest status id: pass the one read under the row lock. `completed_id` is
  # JobStatus.completed.id, looked up by the caller: DraftSweep#sweep does it once, first, so a missing Completed row
  # aborts the run there (fail closed).
  def backs_draft?(gid, status_id, completed_id:)
    self.class.backs_draft?(gid, deleted: is_deleted, stored_gid: shopify_draft_order_id, status_id: status_id,
                                 completed_id: completed_id)
  end

  # THE definition of an order's latest status: the status row with the highest id. SQL, so a whole batch of orders
  # (DraftSweep, .without_drafts, #locked_operation under the lock) and the ordered association (#latest_status) read
  # it the same way.
  LATEST_STATUS_ID_SQL = "(SELECT s.job_status_id FROM job_order_statuses s WHERE s.job_order_id = job_orders.id " \
                         "ORDER BY s.id DESC LIMIT 1)"

  LATEST_STATUS_ROW_SQL = "job_order_statuses.id = (SELECT MAX(s.id) FROM job_order_statuses s " \
                          "WHERE s.job_order_id = job_order_statuses.job_order_id)"

  # The order's CURRENT status as a JobStatus (nil without a status row), read now: one query on LATEST_STATUS_ID_SQL,
  # never cached, no association involved. Use it for every decision (locks, guards, what to serve or charge). For
  # display and lists use #latest_status, which honours preloads (but may be a stale preload or a cached read).
  def current_status
    self.class.uncached { JobStatus.find_by(id: self.class.unscoped.where(id: id).select(Arel.sql(LATEST_STATUS_ID_SQL))) }
  end

  # The latest status row of this order (nil without one): the highest id. The reader of "the status" for DISPLAY and
  # lists (it uses preloaded rows, so no N+1); decisions use #current_status. A loaded association (a preload) is read by id, whatever order it came in; an unloaded one is one
  # query, its `.last` (the association is ordered by id). A row built but not saved (no id yet) is the newest, as
  # with `.last`: the last of those wins over the persisted rows.
  def latest_status
    return latest_job_order_status if !job_order_statuses.loaded? && association(:latest_job_order_status).loaded?
    return job_order_statuses.last unless job_order_statuses.loaded?

    unsaved, saved = job_order_statuses.to_a.partition { |s| s.id.nil? }
    unsaved.last || saved.max_by(&:id)
  end

  # Loads the whole status history with each row's status, once, so the timeline and every #latest_status read on
  # the order page come from it.
  def load_status_history
    ActiveRecord::Associations::Preloader.new(records: [self], associations: { job_order_statuses: :job_status }).call
  end

  # The same rule on plain values (the sweep decides it for many orders from one query): `deleted` the is_deleted
  # flag, `stored_gid` the stored shopify_draft_order_id, `status_id` the latest JobStatus id.
  # `completed_id` is JobStatus.completed.id, looked up by the caller once (the sweep, before its loop).
  def self.backs_draft?(gid, deleted:, stored_gid:, status_id:, completed_id:)
    !deleted && status_id == completed_id && stored_gid == gid
  end

  # JobOrder::DraftSweep's decision about the listed draft `gid` marked for order `order_id`, made AND carried out under
  # ONE row lock: the order is re-read, and only a draft it does not back is deleted (unless Shopify reports it
  # paid), then the stored id is dropped when it is this draft. The check and the delete are one locked operation
  # because a transition into COMPLETED keeps the stored id (.draft_settlement :none), so a draft the database did not
  # back a moment ago can become the live invoice. It is a Shopify call under the row lock, accepted here: the sweep
  # is hourly and only touches orphans.
  #
  # The real guard against deleting an arbitrary gid is the marker re-check, not the visibility of a method: the
  # draft is fetched before it is deleted and must carry this environment's tag and exactly this order's marker
  # (DraftDeletion.delete_unless_completed!(marker:)), so only a draft made for this order here can go.
  #
  # An order whose row is gone has no lock to take and nothing to keep the draft for (never there, or hard-deleted
  # mid-sweep): the draft is settled the same way without a lock. A draft cannot exist for an order that was never
  # committed: a job-order draft is only created by /pay (#checkout_link) on an order that already exists as a
  # committed row, inside that order's own locked transaction, and the marker names that row's id. So a marker whose
  # row is missing means the row was hard-deleted, or this is the wrong database, never an order still being created
  # (the sweep's kill switch covers the second case).
  #
  # TransitionResult value: :kept (the database backs it, or it is paid), :deleted or :cleared; refused
  # :draft_not_voidable (Shopify or the marker said no), :busy, :deadlock. `may_delete: false` (the sweep has used up
  # its cap) keeps a backed draft as :kept but refuses to delete any other, :delete_cap, decided under the lock.
  def self.reconcile_orphan_draft!(order_id, gid, may_delete:, completed_id:)
    # always the locked path: the lock reads the row, and a row that is gone refuses :order_missing
    result = instantiate("id" => order_id).reconcile_draft_under_lock!(gid, may_delete: may_delete, completed_id: completed_id)
    return result unless result.reason == :order_missing

    reconcile_draft_of_missing_order(gid, order_id, may_delete)
  end

  def self.reconcile_draft_of_missing_order(gid, order_id, may_delete)
    return TransitionResult.refused(:delete_cap) unless may_delete

    TransitionResult.done(DraftDeletion.delete_unless_completed!(gid, marker: order_id))
  rescue StaleDraftOrderError => e
    TransitionResult.refused(:draft_not_voidable, e)
  end
  private_class_method :reconcile_draft_of_missing_order

  # The locked half of .reconcile_orphan_draft! (public only for it; the marker re-check is the guard).
  def reconcile_draft_under_lock!(gid, may_delete:, completed_id:)
    locked_operation("reconcile_orphan_draft!", live_only: false, report: false) do |status|
      next TransitionResult.done(:kept) if backs_draft?(gid, status&.id, completed_id: completed_id)
      next TransitionResult.refused(:delete_cap) unless may_delete

      outcome = DraftDeletion.delete_unless_completed!(gid, marker: id)
      update_column(:shopify_draft_order_id, nil) if outcome != :kept && shopify_draft_order_id == gid
      TransitionResult.done(outcome)
    end
  end

  # THE settle rule: which path settles the Shopify draft of an order going from status `from` (nil when there is
  # no transition: the rake on a live order) to `destination` (a JobStatus, or DELETED). The one place it is decided;
  # transitions, deletes and the rake all go through #settle_draft_order!.
  #   destination            from            path
  #   COMPLETED              any             :none    waiting for payment: /pay serves the draft while current
  #   any status but DELETED PAID            :none    leaving PAID: entering it already settled the draft
  #   PAID, PICKED_UP        any other       :paid    money is (being) taken
  #   DELETED                PAID, PICKED_UP :paid    money was taken: the payment record must survive the delete
  #   anything else          any             :unpaid  (re-quoted, back to staff, approved, processing, declined,
  #                                                    reminded, or a delete of an unpaid order)
  def self.draft_settlement(from, destination)
    return :none if destination == JobStatus.completed
    return :none if !from.nil? && from == JobStatus.paid && destination != DELETED # nil (no status) is never Paid

    money_taken_status?(destination == DELETED ? from : destination) ? :paid : :unpaid
  end

  # The draft rule for an order going from `from` to `destination` (see .draft_settlement). A live Shopify draft is
  # a payable invoice whose URL the customer may already have, whatever the order's status. The caller holds the
  # row lock; returns :kept, :deleted, :cleared, or nil when there was nothing to do.
  # - :paid: getDraftOrder first, because a draft Shopify reports COMPLETED is kept (:kept; the customer paid
  #   through it, it is the payment record), a vanished one is cleared (:cleared), an open one (paid in store) is
  #   deleted, so it cannot be paid a second time.
  # - :unpaid: the draft is deleted first, one Shopify call. Only when Shopify deleted nothing is it asked why:
  #   gone (:cleared), COMPLETED (paid: refused), anything else refused.
  # Fails closed (StaleDraftOrderError, any Shopify/config error included; database errors are not Shopify's and
  # propagate), so a destination that would leave a payable invoice behind is refused, and the caller's
  # transaction rolls back. Used by #enter_status!, #soft_delete! and #retire_stale_draft! (legacy rows).
  def settle_draft_order!(from, destination)
    path = self.class.draft_settlement(from, destination)
    return if shopify_draft_order_id.blank? || path == :none

    shopify_fail_closed { path == :paid ? settle_for_paid_order : delete_draft_unless_paid }
  end

  # Applies the draft rule to the order as it stands (rake job_orders:retire_stale_drafts), for a row written
  # before transitions and deletes settled drafts: DELETED when the order is soft-deleted, else its current status.
  # A TransitionResult whose value is the outcome of #settle_draft_order! or :skipped (no draft, no status, or
  # waiting for payment, where the draft is the invoice).
  def retire_stale_draft!
    locked_operation("retire_stale_draft!", live_only: false) do |status|
      # a deleted order always settles as a delete (an unpaid one when it has no status); a live order has no
      # transition (from nil) and, with no status, nothing to settle
      next TransitionResult.done(:skipped) if status.nil? && !is_deleted

      outcome = is_deleted ? settle_draft_order!(status, DELETED) : settle_draft_order!(nil, status)
      TransitionResult.done(outcome || :skipped)
    end
  end

  def self.retire_stale_draft!(id)
    find_by(id: id)&.retire_stale_draft! || TransitionResult.refused(:order_missing)
  end

  # The one way an order is deleted (JobOrdersController#destroy): soft delete under the row lock, with the order's
  # Shopify draft settled in the same transaction by the draft rule for DELETED (.draft_settlement): an unpaid
  # order's draft is deleted, fail closed; a paid order's (PAID, PICKED_UP) COMPLETED draft is kept as the payment
  # record, an open one deleted, a gone one cleared. A deleted order leaves no payable invoice behind and a refused
  # settle leaves it as it was. `actor` must be allowed to delete in the status read under the lock (#deletable_by?),
  # else :not_deletable. Deleting an already deleted order is :order_missing (as for every other operation).
  def soft_delete!(actor:)
    locked_operation("soft_delete!") do |status|
      next TransitionResult.refused(:not_deletable) unless deletable_by?(actor, status)

      settle_draft_order!(status, DELETED)
      update_columns(is_deleted: true, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations -- soft delete skips validations and callbacks on purpose, only the flag and timestamp change
      TransitionResult.done
    end
  end

  def total_price
    snapshot = quote_snapshot
    preload_quote_options(snapshot)
    tasks_total = snapshot.tasks.sum do |task|
      quote = task.job_task_quote
      next 0 if quote.nil?

      quote.total + quote.job_task_quote_options.sum { |opt| opt.price || 0 }
    end
    tasks_total + snapshot.line_items.sum { |li| li.price || 0 }
  end

  def shopify_draft_order_line_items
    snapshot = quote_snapshot
    preload_option_names(snapshot)
    quote_lines(snapshot, titles: true).map { |line| generate_line_item(line[:title], line[:amount]) } +
      [generate_line_item("Line Items Total", snapshot.line_items.sum { |li| li.price || 0 })]
  end

  # The tasks the printable invoice lists, from the same snapshot as #total_price (so the lines and the total agree),
  # with everything the invoice shows for them loaded: quote options and their names, and the job service and its
  # group of the tasks that have a service line (only those are shown).
  def invoice_tasks
    snapshot = quote_snapshot
    preload_option_names(snapshot)
    with_service_line = snapshot.tasks.select { |task| task.job_task_quote&.service_total.to_f.positive? }
    ActiveRecord::Associations::Preloader.new(records: with_service_line, associations: { job_service: :job_service_group }).call
    snapshot.tasks
  end

  def expedited?
    job_tasks.expedited.exists?
  end

  # The ids of the given orders that have an expedited task; one query however many orders.
  def self.expedited_ids(orders)
    JobTask.expedited.where(job_order_id: orders.map(&:id)).distinct.pluck(:job_order_id).to_set
  end

  private

  # Only a newly chosen assignee is checked, so an order whose assignee has since lost the staff role (or been
  # deleted: the default scope hides them) stays editable for its other fields.
  def assigned_staff_must_be_staff
    return if assigned_staff_id.nil? || assigned_staff&.staff?

    errors.add(:assigned_staff, I18n.t("job_orders.alerts.assign_staff_not_staff"))
  end

  # The one operation on a locked order (#transition!, #apply_owner_change!, #checkout_link, #soft_delete!,
  # #retire_stale_draft!): its own transaction (ApplicationRecord.own_transaction: every lock wait is bounded, and it
  # refuses to run inside a caller's transaction), the order row locked and reloaded, the latest status read under
  # the lock and yielded. The block returns a TransitionResult (done, or a refusal it decided itself).
  # Only these are turned into results:
  # - LockWaitTimeout (:busy) and Deadlocked (:deadlock), wherever in the transaction they are raised (the order
  #   row's lock, a child row's lock inside the work): both are properties of the transaction, which rolled back;
  # - the order gone (:order_missing), only from taking the order's row lock (#lock_row!);
  # - the domain errors the work raises on purpose: StaleDraftOrderError (the draft could not be settled),
  #   ChangeInvalid (#apply_change), StatusRowInvalid (#write_status_row!).
  # Anything else the work raises (a bad blob id, a NOT NULL violation in a price column) is not a refusal: it
  # rolls the transaction back and propagates.
  # A soft-deleted order is refused as :order_missing unless the operation works on deleted orders (`live_only:
  # false`): nothing may be changed on, or collect money for, a deleted order.
  # Order of work: a Shopify call cannot be rolled back, so inside an operation it is the last step that touches rows
  # other than the order's own locked row (the block's writes and the status row come first; after the Shopify call
  # only the order row, already locked, is updated). A database or lock error after a Shopify mutation still rolls
  # the transaction back while Shopify keeps the change (a created draft no order points at). That is not tracked
  # here: every job-order draft carries a marker naming its order ("job_order:<id>"), and
  # JobOrder::DraftSweep (rake job_orders:sweep_orphan_drafts, run regularly by JobOrderDraftSweepJob) deletes the
  # open drafts the database does not point at.
  # On any refusal made from an exception the record is reloaded (unsaved in-memory changes do not survive it).
  def locked_operation(label, live_only: true, report: true)
    status = nil
    result = self.class.own_transaction("JobOrder##{label}") do
      lock_row!
      next TransitionResult.refused(:order_missing) if live_only && is_deleted

      # the status, read under the lock (#current_status: fresh, not the association, which may be a stale preload)
      status = current_status
      yield status
    end
    result.with(status: status)
  rescue OrderMissing => e
    refuse_from(e.cause, :order_missing, label, report: report)
  rescue ActiveRecord::LockWaitTimeout => e
    refuse_from(e, :busy, label, report: report)
  rescue ActiveRecord::Deadlocked => e
    refuse_from(e, :deadlock, label, report: report)
  rescue StaleDraftOrderError => e
    refuse_from(e, :draft_not_voidable, label, report: report)
  rescue ChangeInvalid => e
    refuse_from(e, :change_invalid, label, report: report)
  rescue ServicePriceMissing => e
    refuse_from(e, :service_price_missing, label, report: report)
  rescue StatusRowInvalid => e
    refuse_from(e, :invalid_status_row, label, report: report)
  end

  # FOR UPDATE on the order's row, re-reading it (so the snapshots and associations are dropped). The only place
  # a RecordNotFound means "the order is gone".
  def lock_row!
    lock!
  rescue ActiveRecord::RecordNotFound
    raise OrderMissing
  end

  # What is reported: a refusal that is a bug or an outage is an error; a race lost or the caller's invalid input is
  # an info line only. A deadlock is not benign: the lock order is wrong somewhere.
  REPORTED_REFUSALS = %i[draft_not_voidable invalid_status_row deadlock].freeze

  # The one place a refusal made from an exception is reported and logged (the Shopify error behind
  # :draft_not_voidable, a status row that did not validate, the messages of :change_invalid ...). The
  # transaction has rolled back; the record is re-read so it does not keep the draft id or status row the failed
  # attempt changed in memory.
  def refuse_from(error, reason, label, report: true)
    line = "[JobOrder##{label}] ##{id} refused (#{reason}): #{error.class}: #{error.message}"
    if report && REPORTED_REFUSALS.include?(reason)
      context = { job_order_id: id, operation: label, refusal: reason, where: "JobOrder##{label.split.first}" }
      Rails.error.report(error, handled: true, context: context)
      Rails.logger.error(line)
    else
      Rails.logger.info(line)
    end
    begin
      reload
    rescue ActiveRecord::RecordNotFound
      nil # deleted: nothing to re-read
    end
    TransitionResult.refused(reason, error)
  end

  # A destination where the customer may already have paid through the draft: the one paid-settle rule
  # (DraftDeletion.delete_unless_completed!), then the id is dropped unless the draft is kept as the payment record.
  # `marker: nil` on purpose: this is the order's OWN stored draft, which may predate the marker (rake
  # job_orders:retire_stale_drafts exists for those), so no marker can be demanded of it.
  def settle_for_paid_order
    outcome = DraftDeletion.delete_unless_completed!(shopify_draft_order_id, marker: nil)
    update_column(:shopify_draft_order_id, nil) unless outcome == :kept
    outcome
  end

  # An unpaid destination: delete the draft (one Shopify call; a paid one refuses the destination, see
  # DraftDeletion.delete) and drop the id, which the caller's transaction rolls back on refusal.
  def delete_draft_unless_paid
    outcome = DraftDeletion.delete(shopify_draft_order_id, paid: :refuse, record: "JobOrder #{id}")
    update_column(:shopify_draft_order_id, nil)
    outcome
  end

  # Refuses (rolling the transition back) a destination that needs a priced quote while a service line has no
  # price. The block's writes are in the database by now, so the snapshot is read again.
  def require_priced_services!(to)
    return unless self.class.priced_quote_status?(to)

    @quote_snapshot = nil
    missing = service_price_missing_error
    raise missing if missing
  end

  # The caller's own writes, made inside the row lock: their validation failures are ChangeInvalid (nothing is
  # committed). Anything else propagates.
  def apply_change
    yield
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed => e
    raise ChangeInvalid, e
  end

  def shopify_fail_closed(&) = DraftDeletion.fail_closed(&)

  # the draft id and the fingerprint of the quote it was created from are written in one UPDATE. The line
  # items the concern sent were built from the same #quote_snapshot as #quote_fingerprint.
  def store_shopify_draft_order_id(new_id)
    update_columns(shopify_draft_order_id: new_id, shopify_draft_order_fingerprint: quote_fingerprint)
  end

  # A job order makes its draft only inside #checkout_link_under_lock: the order row is locked and its stored id
  # cleared, so no other request can store a draft meanwhile and the new one is stored straight away. A draft whose
  # transaction rolls back afterwards is one no order points at, which JobOrder::DraftSweep removes.
  def create_shopify_draft_order
    new_id, = create_remote_draft_order
    store_shopify_draft_order_id(new_id)
    fetch_shopify_draft_order
  end

  # Loads the quote options of the snapshot's quotes in one query (a no-op for quotes that already have them).
  def preload_quote_options(snapshot)
    ActiveRecord::Associations::Preloader.new(
      records: snapshot.tasks.filter_map(&:job_task_quote), associations: :job_task_quote_options
    ).call
  end

  def preload_option_names(snapshot)
    preload_quote_options(snapshot)
    quote_options = snapshot.tasks.flat_map { |task| task.job_task_quote&.job_task_quote_options.to_a }
    ActiveRecord::Associations::Preloader.new(records: quote_options, associations: :job_option).call
  end

  # The task components of `snapshot`, in (task id, component) order:
  # { key: [task id, component], amount: BigDecimal, title: draft line title (only with titles:, which needs the
  # options' names preloaded, see #preload_option_names) }.
  def quote_lines(snapshot, titles: false)
    preload_quote_options(snapshot)
    snapshot.tasks.flat_map do |task|
      quote = task.job_task_quote
      quote.nil? ? [] : task_quote_lines(task, quote, titles)
    end
  end

  # One task's lines of #quote_lines: the service fee, the parts fee when parts are charged, then each option.
  def task_quote_lines(task, quote, titles)
    lines = [{ key: [task.id, "service"], amount: quote.price, title: titles && "#{task.title} Service Fee" }]
    if parts_charged?(quote)
      lines << { key: [task.id, "parts"], amount: quote.service_price * quote.service_quantity,
                 title: titles && "#{task.title} Parts Fee" }
    end
    quote.job_task_quote_options.sort_by(&:job_option_id).each do |opt|
      lines << { key: [task.id, "option:#{opt.job_option_id}"], amount: opt.price,
                 title: titles && "#{task.title} #{opt.job_option.name}" }
    end
    lines
  end

  def parts_charged?(quote)
    (quote.service_price || 0).positive? && (quote.service_quantity || 0).positive?
  end

  # checkout_link's decision under the row lock: [invoice_url or nil, whether the order was sent back to staff].
  # Every Shopify call is fail closed (StaleDraftOrderError), so the pay page shows "temporarily unavailable" with
  # the transaction rolled back; the stored id is only ever cleared for a confirmed-gone or deleted draft, so a
  # transient error never loses it.
  def checkout_link_under_lock(latest)
    return TransitionResult.done([nil, false]) unless latest == JobStatus.completed

    state, url = shopify_fail_closed { probe_draft_order }
    return TransitionResult.done([nil, false]) if state == :error
    return TransitionResult.done([url, false]) if state == :found && draft_order_current?
    return send_back_for_requote(latest) if state == :found && shopify_draft_order_fingerprint.present?

    retire_unusable_draft(state)
    TransitionResult.done([shopify_fail_closed { create_draft_order_keeping_id }, false])
  end

  # A fingerprinted draft that no longer matches the quote: the order goes back to staff and no link is served.
  def send_back_for_requote(latest)
    enter_status!(JobStatus.staff_approval, from: latest, actor: user, reason: "invoice_mismatch")
    TransitionResult.done([nil, true])
  end

  # A legacy draft is deleted by the one refused-delete rule (a vanished one is :cleared, a paid one refuses; fail
  # closed); a confirmed-gone id is dropped.
  def retire_unusable_draft(state)
    if state == :found
      shopify_fail_closed { delete_draft_unless_paid }
    elsif shopify_draft_order_id.present?
      update_column(:shopify_draft_order_id, nil)
    end
  end

  def change_fingerprints
    [quote_fingerprint, work_fingerprint]
  end

  # The one place a status row is added (#transition!, the owner change, /pay's send-back). Caller holds the row
  # lock. The draft is settled in the same transaction (#settle_draft_order!; an order leaving PAID needs no Shopify
  # call, so staff can record pick-ups during a Shopify outage: see .draft_settlement).
  def enter_status!(to, from:, actor:, reason: nil)
    write_status_row!(to, actor, reason)
    settle_draft_order!(from, to)
  end

  def transition_refusal(latest, from, approval_token, expected_status_row_id)
    return TransitionResult.refused(:wrong_state) if wrong_state_for_transition?(latest, from, expected_status_row_id)
    return unless approval_token && self.class.from_approval_token(approval_token)&.id != id

    TransitionResult.refused(:link_spent)
  end

  def wrong_state_for_transition?(latest, from, expected_status_row_id)
    latest.nil? || !Array.wrap(from).include?(latest) ||
      (expected_status_row_id && newest_status_row_id != expected_status_row_id)
  end

  def newest_status_row_id
    job_order_statuses.reorder(id: :desc).limit(1).pick(:id)
  end

  def write_status_row!(to, actor, reason)
    job_order_statuses.create!(job_status: to, user: actor, reason: reason)
  rescue ActiveRecord::RecordInvalid, ActiveRecord::NotNullViolation => e
    raise StatusRowInvalid, e
  end

  # [:found, invoice_url] | [:gone, nil] (blank id or Shopify says it no longer exists) | [:error, nil]
  def probe_draft_order
    return [:gone, nil] if shopify_draft_order_id.blank?

    state, draft = fetch_shopify_draft_order_result
    [state, state == :found ? draft['invoiceUrl'] : nil]
  end

  # Creates the draft. The id is stored (update_column) right after Shopify accepts the create; if the follow-up
  # fetch then raises (not a database error), swallow that so the surrounding locked operation COMMITS the id (a rolled-back id
  # would orphan a payable draft and the next /pay would create a second one). A failure BEFORE the id is
  # stored propagates.
  def create_draft_order_keeping_id
    shopify_draft_order&.dig('invoiceUrl')
  rescue ActiveRecord::ActiveRecordError
    raise # a database error (a lock wait, a deadlock) is not the follow-up fetch's: the operation maps or propagates it
  rescue StandardError => e
    raise if shopify_draft_order_id.blank?

    Rails.error.report(e, handled: true, context: { job_order_id: id, where: "JobOrder#create follow-up fetch" })
    nil
  end

  # Amounts are normalized to BigDecimal (nil => 0) so nil/0.0 and Float/BigDecimal compare equal.
  def generate_line_item(name, unit_amount)
    unit_amount = BigDecimal((unit_amount || 0).to_s)
    {
      quantity: 1,
      title: name,
      originalUnitPriceWithCurrency: {
        amount: unit_amount,
        currencyCode: "CAD",
      }
    }
  end

  def self.shopify_draft_order_key_name
    'job_order'
  end
end
