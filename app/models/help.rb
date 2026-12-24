# frozen_string_literal: true

# A help request sent from the web help form (source help_page) or from the apps (PUT /send_email and
# POST /api/v1/support_requests, source app). The request that sends it only saves the row and queues
# HelpFilingJob (submit); the job then mails the copies and opens the GitHub issue (file!).
#
# Each step is done once: a run first claims the step in one UPDATE, does it with no transaction or lock open, and
# only then records it (mailed_at, filed_at). A step that fails gives its claim back; a claim older than
# CLAIM_TIMEOUT (a run that died) can be taken again. A job that could not be queued, or that gave up, leaves the
# row unfinished, and HelpFilingSweepJob queues it again (queue_unfinished).
class Help < ApplicationRecord
  has_rich_text :comments
  belongs_to :user, optional: true

  HELP_PAGE = "help_page"
  APP = "app"
  ZWJ = "‍"

  # Longest typed name and address kept (the /api/v1 contract uses the same limits). Subject, comments and app version
  # are kept in full on every path; /api/v1 caps them itself, and the GitHub issue gets a bounded copy.
  MAX_LENGTH = { name: 200, email: 254 }.freeze
  # The help form's "Type of request". The value stored is the one the form posts, in English whatever the page
  # language; the key names its label (help.show.request_types).
  REQUEST_TYPES = { general: "General question", technical: "Technical issue", feature: "Feature request",
                    other: "Other" }.freeze
  # GitHub refuses a title over 256 or a body over 65536 characters; the issue text is cut below that (after
  # defanging, which lengthens it) and says so. The mails always carry the full text.
  ISSUE_TITLE_MAX = 250
  ISSUE_BODY_MAX = 60_000
  TRUNCATED_TITLE = " (truncated)"
  TRUNCATED_BODY = "\n\n(truncated; full text in the team mail)"
  # A claim on a step is taken again after this long: longer than the GitHub calls can take (see GithubIssuesService).
  CLAIM_TIMEOUT = 5.minutes
  # The sweep queues an unfinished request again when the row has not changed for this long.
  RESEND_AFTER = 15.minutes
  # Queued again this many times at most (about an hour and a half); the claim after the last one reports the
  # request and leaves it for staff. With HelpFilingJob::ATTEMPTS that is at most 21 runs per request.
  MAX_RESENDS = 6
  # Failures of the queue (its database being down, the queue refusing the job).
  QUEUE_ERRORS = [ActiveRecord::ActiveRecordError, ActiveJob::EnqueueError].freeze
  # Rows saved before the filing job existed have no source; the request that saved them did their work.
  UNFINISHED = "source IS NOT NULL AND (filed_at IS NULL OR mailed_at IS NULL)"

  # A blank type counts as none: the apps send none, and older requests have none.
  normalizes :type_of_request, with: ->(type) { type.presence }

  # A typed name and address are checked; an account's own (from the apps) were checked when the account saved them.
  with_options unless: :sender_from_account? do
    validates :name, presence: true, length: { minimum: 2, maximum: MAX_LENGTH[:name] }
    validates :email, presence: true, length: { maximum: MAX_LENGTH[:email] },
                      format: { with: URI::MailTo::EMAIL_REGEXP }
  end
  validates :subject, presence: true, length: { minimum: 10 }
  validates :comments, presence: true
  validates :source, inclusion: { in: [HELP_PAGE, APP] }
  validates :type_of_request, inclusion: { in: REQUEST_TYPES.values }, allow_nil: true

  scope :unfinished, -> { where(UNFINISHED) }
  # Unfinished requests sent since `since` that were queued again more than MAX_RESENDS times: the sweep reported them
  # and gave up.
  scope :given_up, ->(since:) { unfinished.where("resends > ?", MAX_RESENDS).where(created_at: since..) }
  # Unfinished requests the sweep is still queueing again: not given up, and unchanged for more than RESEND_AFTER
  # (the same updated_at window the sweep claims on, so a request whose job is still running is not counted).
  scope :retrying, -> { unfinished.where(resends: ..MAX_RESENDS).where(updated_at: ...RESEND_AFTER.ago) }

  # Keeps the text readable: a zero-width joiner after @ and # (and GH-) stops GitHub from
  # linking, and < > & are escaped so no raw HTML gets through. The issues repository is private, but a mention left
  # as it is would notify the people who can read it.
  def self.defang(text)
    text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
        .gsub(/@(?=\w)/, "@#{ZWJ}").gsub(/#(?=\w)/, "##{ZWJ}").gsub(/\bGH-(?=\d)/i) { |m| "#{m}#{ZWJ}" }
  end

  # The label of a stored type of request, in the current language.
  def self.request_type_label(type)
    I18n.t("help.show.request_types.#{REQUEST_TYPES.key(type)}")
  end

  # A request from +user+ (nil for a guest). From the apps a signed-in sender's name and email are the account's;
  # on the web form the typed ones are kept as the contact details.
  def self.compose(fields, user:, source:)
    fields = fields.merge(name: user.name, email: user.email) if user && source == APP
    new(fields.merge(user: user, source: source))
  end

  # Queues HelpFilingJob for every unfinished request whose row has not changed for RESEND_AFTER, at most
  # MAX_RESENDS times each, and reports the ones claimed once more after that; returns how many were queued.
  # The rows are claimed first, in one statement that counts the claim and moves the row out of the due window,
  # so an overlapping run claims none of them.
  def self.queue_unfinished
    given_up, due = claim_unfinished.sort_by(&:id).partition { |help| help.resends > MAX_RESENDS }
    given_up.each(&:report_given_up)
    due.count(&:requeue)
  end

  def self.claim_unfinished
    sql = <<~SQL.squish
      UPDATE #{table_name} SET resends = resends + 1, updated_at = :now
      WHERE #{UNFINISHED} AND updated_at < :due_before AND resends <= :max_resends
      RETURNING *
    SQL
    find_by_sql([sql, { now: Time.current, due_before: RESEND_AFTER.ago, max_resends: MAX_RESENDS }])
  end
  private_class_method :claim_unfinished

  # Saves the request and queues its job. Returns whether it was saved: a job that cannot be queued does not
  # change that (queue_filing reports it and the sweep queues it again).
  def submit
    return false unless save

    queue_filing
    true
  end

  # Queues the job that files and mails this saved request. Returns whether the job was queued; a queue that
  # cannot take it is reported, not raised.
  def queue_filing
    HelpFilingJob.perform_later(id)
    true
  rescue *QUEUE_ERRORS => e
    Rails.error.report(e, handled: true, context: { job: "HelpFilingJob", help_id: id })
    false
  end
  alias requeue queue_filing

  # Does what is left: the mails first (they do not wait for GitHub), then the GitHub issue. Returns whether the
  # request is finished.
  def file!
    mail_copies
    file_issue
    finished?
  end

  # Queues the mails, both or none, in one insert into the queue, the team's copy first; once. A run that stops
  # after the insert and before the mail time is recorded leaves its claim, and the run that takes the claim after
  # CLAIM_TIMEOUT queues a second set of mails.
  def mail_copies
    run_once(:mailed_at, :mailing_claimed_at) do
      ActionMailer.deliver_all_later(*mails)
      {}
    end
  end

  # Opens the GitHub issue (text defanged, title and body bounded) and stores its number; once. Returns whether the issue exists.
  def file_issue
    run_once(:filed_at, :filing_claimed_at) do
      issue = GithubIssuesService.new.create_issue(**issue_fields)
      number = issue && issue[:number]
      { gh_issue_number: number } if number.present?
    end
  end

  def finished?
    filed_at.present? && mailed_at.present?
  end

  def report_given_up
    Rails.error.report(RuntimeError.new("Help request was not filed and mailed after #{MAX_RESENDS} resends"),
                       handled: true, context: { help_id: id, filed: filed_at.present?, mailed: mailed_at.present? })
  end

  private

  def issue_fields
    defang = self.class.method(:defang)
    { reporter: defang.(name),
      title: defang.(subject).truncate(ISSUE_TITLE_MAX, omission: TRUNCATED_TITLE),
      body: issue_body(defang.(comments.to_plain_text)) }
  end

  # The type of request, when there is one (a value of REQUEST_TYPES, never other typed text), then the typed text;
  # the two are bounded together.
  def issue_body(text)
    type_line = "**Type of request:** #{type_of_request}\n\n" if type_of_request
    "#{type_line}#{text}".truncate(ISSUE_BODY_MAX, omission: TRUNCATED_BODY)
  end

  def sender_from_account?
    user.present? && source == APP
  end

  # Claims the step, runs the block outside any transaction and records what it returns with the step's time
  # (nil: not done, the claim is given back). Returns whether the step is done, read from the row when the claim
  # fails: another run may have done it since this record was loaded, or may hold it.
  def run_once(done, claim, &)
    return true if self[done]

    mine = claim_step(done, claim)
    return refresh(done) unless mine

    record_step(done, claim, mine, run_claimed(claim, mine, &))
  end

  # Takes the claim in one UPDATE and returns its time (whole microseconds, as stored), or nil when the step is
  # done or another run holds a claim younger than CLAIM_TIMEOUT.
  def claim_step(done, claim)
    now = Time.current.floor(6)
    column = self.class.arel_table[claim]
    open = self.class.where(id: id, done => nil).where(column.eq(nil).or(column.lt(now - CLAIM_TIMEOUT)))
    now if open.update_all(claim => now) == 1
  end

  # A step that raises gives its claim back, so the next run does not wait for CLAIM_TIMEOUT; the step's own error
  # is raised, also when giving the claim back fails (that failure is reported).
  def run_claimed(claim, mine)
    yield
  rescue StandardError
    release(claim, mine)
    raise
  end

  # Records the step only while this run still holds its claim (a run that outlived CLAIM_TIMEOUT lost it to
  # another run, whose claim stays); a step that did nothing gives the claim back the same way.
  def record_step(done, claim, mine, recorded)
    recorded ? record_owned(done, claim, mine, recorded) : release(claim, mine)
    refresh(done)
  end

  # A step done after its claim was taken over is not recorded and is reported: the run holding the claim does it
  # again, so a second issue or a second set of mails may follow.
  def record_owned(done, claim, mine, recorded)
    now = Time.current
    owned = self.class.where(id: id, claim => mine)
    return assign_attributes(recorded) if owned.update_all(recorded.merge(done => now, claim => nil, updated_at: now)) == 1

    Rails.error.report(RuntimeError.new("Help request step was done after its claim was taken over"),
                       handled: true, context: { help_id: id, step: done.to_s })
  end

  # Gives this run's claim back, if it still holds it. A failure here is reported, not raised: the claim then times
  # out after CLAIM_TIMEOUT, and the caller's own error (if any) is the one that matters.
  def release(claim, mine)
    self.class.where(id: id, claim => mine).update_all(claim => nil)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true, context: { help_id: id, step_claim: claim })
  end

  # Reads the step's time from the row (another run may have recorded it) and returns whether it is done.
  def refresh(done)
    self[done] = self.class.where(id: id).pick(done)
    self[done].present?
  end

  # Signed in: a copy to the team (first) and one to the account's own address, never the typed one, which is
  # only the contact address. Guest (or an account deleted since): one mail to the team, the typed address in
  # Reply-To.
  def mails
    text = comments.to_plain_text
    return [guest_mail(text)] unless user

    args = [name, user.email, subject, text, share_email, app_version]
    %i[issue_email_copy_to_team issue_email].map { |mail| MsrMailer.public_send(mail, *args, **account_mail_options) }
  end

  def guest_mail(text)
    MsrMailer.issue_email_to_team(name, email, subject, text, app_version, via: via, **type_option)
  end

  # The typed address is the contact address; the web form's mails also show the account.
  def account_mail_options
    { contact_email: email, account: (user if source == HELP_PAGE), **type_option }
  end

  # Left out when there is none, so the queued mail also runs on a version that does not know the option.
  def type_option
    { type_of_request: type_of_request }.compact
  end

  def via
    source == HELP_PAGE ? "the MakerRepo help page" : "the MakerRepo app"
  end
end
