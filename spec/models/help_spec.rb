require "rails_helper"

RSpec.describe Help, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  def valid_attrs(**over)
    { name: "Pat", email: "pat@example.test", subject: "A long enough subject", comments: "Something broke",
      source: Help::APP }.merge(over)
  end

  it "is valid with name, email, subject (10+ chars) and comments" do
    expect(Help.new(valid_attrs)).to be_valid
  end

  it "validates name length, email format, subject length and comments presence" do
    expect(Help.new(valid_attrs(name: "P"))).not_to be_valid
    expect(Help.new(valid_attrs(email: "nope"))).not_to be_valid
    expect(Help.new(valid_attrs(subject: "short"))).not_to be_valid
    expect(Help.new(valid_attrs(comments: ""))).not_to be_valid
    expect(Help.new(valid_attrs(source: nil))).not_to be_valid
    expect(Help.new(valid_attrs(source: Help::HELP_PAGE))).to be_valid
  end

  it "takes a type of request from the list, or none; a blank one counts as none" do
    expect(Help.new(valid_attrs(type_of_request: nil))).to be_valid
    expect(Help.new(valid_attrs(type_of_request: ""))).to have_attributes(type_of_request: nil, valid?: true)
    help = Help.new(valid_attrs(type_of_request: "Something else"))
    expect(help).not_to be_valid
    expect(help.errors.full_messages).to eq(["Type of request Selection is not valid."])
  end

  it "has a database check that allows every type of the list and no other" do
    help = Help.create!(valid_attrs)
    Help::REQUEST_TYPES.each_value do |type|
      help.update!(type_of_request: type)
      expect(Help.find(help.id).type_of_request).to eq(type)
    end
    expect { Help.transaction(requires_new: true) { help.update_column(:type_of_request, "Else") } }
      .to raise_error(ActiveRecord::CheckViolation, /helps_type_of_request_check/)
  end

  it "labels each type in English and French" do
    labels = ->(locale) { I18n.with_locale(locale) { Help::REQUEST_TYPES.values.map { Help.request_type_label(_1) } } }

    expect(labels.call(:en)).to eq(["General question", "Technical issue", "Feature request", "Other"])
    expect(labels.call(:fr)).to eq(["Question générale", "Problème technique", "Demande de fonctionnalité", "Autre"])
  end

  it "keeps who sent it, from where and the subject" do
    user = create(:user, :regular_user)
    help = Help.create!(valid_attrs(user: user, share_email: "1", app_version: "2.4.1"))
    expect(Help.find(help.id)).to have_attributes(user: user, name: "Pat", email: "pat@example.test", share_email: true,
                                                  subject: "A long enough subject", app_version: "2.4.1", source: "app",
                                                  filed_at: nil, mailed_at: nil, resends: 0)
  end

  it "saves without calling GitHub" do
    expect_any_instance_of(GithubIssuesService).not_to receive(:create_issue)
    help = Help.create!(valid_attrs)
    expect(help.gh_issue_number).to be_nil
  end

  it "opens a GitHub issue on file_issue and stores the issue number and when (stubbed in test)",
     mutant_expression: ["Help", "Help#file_issue"] do
    help = Help.create!(valid_attrs)
    freeze_time do
      expect(help.file_issue).to be(true)
      expect(help.reload).to have_attributes(gh_issue_number: "111", filed_at: Time.current)
    end
  end

  it "opens the issue once: a second file_issue does not call GitHub",
     mutant_expression: ["Help", "Help#file_issue"] do
    help = Help.create!(valid_attrs)
    help.file_issue
    expect_any_instance_of(GithubIssuesService).not_to receive(:create_issue)
    expect(Help.find(help.id).file_issue).to be(true)
  end

  it "keeps the saved report unfiled when no issue number comes back",
     mutant_expression: ["Help", "Help#file_issue"] do
    allow_any_instance_of(GithubIssuesService).to receive(:create_issue).and_return({ number: nil })
    help = Help.create!(valid_attrs)
    expect(help.file_issue).to be(false)
    expect(help.reload).to have_attributes(gh_issue_number: nil, filed_at: nil)
    expect(Help.unfinished).to include(help)
  end

  it "treats a failed GitHub call (false) as no issue",
     mutant_expression: ["Help", "Help#file_issue"] do
    allow_any_instance_of(GithubIssuesService).to receive(:create_issue).and_return(false)
    expect(Help.create!(valid_attrs).file_issue).to be(false)
  end

  describe ".defang" do
    it "leaves plain text unchanged" do
      expect(Help.defang("Printer 3 won't start, 50% done")).to eq("Printer 3 won't start, 50% done")
    end

    it "breaks mentions and cross-references and escapes HTML" do
      expect(Help.defang("@a @b/c #1 <b>")).to eq("@\u200Da @\u200Db/c #\u200D1 &lt;b&gt;")
    end
  end

  it "always defangs the text of the public GitHub issue",
     mutant_expression: ["Help", "Help#file_issue"] do
    seen = nil
    allow_any_instance_of(GithubIssuesService).to receive(:create_issue) { |_s, **kw| seen = kw; { number: 1 } }
    help = Help.create!(valid_attrs(name: "Pat @x", subject: "About #12 and more", comments: "hi @someone #1"))
    help.file_issue
    expect(seen).to eq(reporter: "Pat @\u200Dx", title: "About #\u200D12 and more", body: "hi @\u200Dsomeone #\u200D1")
  end

  describe "#mail_copies" do
    it "queues the mails once and records when", mutant_expression: ["Help#mail_copies", "Help#mails"] do
      help = Help.create!(valid_attrs)
      expect { help.mail_copies }.to have_enqueued_mail(MsrMailer, :issue_email_to_team).once
      expect(help.reload.mailed_at).to be_present
      expect { Help.find(help.id).mail_copies }.not_to have_enqueued_mail
    end

    it "queues mails that name the type of request only when there is one",
       mutant_expression: ["Help#mail_copies", "Help#mails", "Help#account_mail_options"] do
      queued = lambda do |**attributes|
        help = Help.create!(valid_attrs(**attributes))
        expect { help.mail_copies }.to have_enqueued_mail.at_least(:once)
        enqueued_jobs.map { |job| job["arguments"].to_json.include?("type_of_request") }.tap { enqueued_jobs.clear }
      end
      user = create(:user, :regular_user)

      expect(queued.call).to eq([false])
      expect(queued.call(user: user)).to eq([false, false])
      expect(queued.call(type_of_request: "Other")).to eq([true])
      expect(queued.call(user: user, type_of_request: "Other")).to eq([true, true])
    end
  end

  describe "steps run outside the row's transaction" do
    # The queue may take a job only once the current transaction commits; the mail time must not be recorded first.
    it "records no mail time when the mails fail to reach the queue after the caller's transaction" do
      help = Help.create!(valid_attrs)
      allow(ActionMailer).to receive(:deliver_all_later) do
        ActiveRecord.after_all_transactions_commit { raise ActiveRecord::ConnectionNotEstablished, "queue down" }
      end
      expect { help.mail_copies }.to raise_error(ActiveRecord::ConnectionNotEstablished)
      expect(Help.find(help.id).mailed_at).to be_nil
    end

    it "calls GitHub with no transaction or row lock of its own open",
       mutant_expression: ["Help", "Help#file_issue"] do
      help = Help.create!(valid_attrs)
      outside = Help.connection.open_transactions
      inside = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do
        inside = Help.connection.open_transactions
        { number: 3 }
      end
      help.file_issue
      expect(inside).to eq(outside)
    end

    it "queues the mails with no transaction of its own open" do
      help = Help.create!(valid_attrs)
      outside = Help.connection.open_transactions
      inside = nil
      allow(ActionMailer).to receive(:deliver_all_later) { inside = Help.connection.open_transactions }
      help.mail_copies
      expect(inside).to eq(outside)
    end
  end

  describe "step claims", mutant_expression: ["Help", "Help#claim_step", "Help#release", "Help#file_issue"] do
    it "does not run a step another run holds, and takes it again once the claim is stale" do
      help = Help.create!(valid_attrs)
      help.update_columns(filing_claimed_at: 1.minute.ago)
      expect_any_instance_of(GithubIssuesService).not_to receive(:create_issue)
      expect(help.file_issue).to be(false)
      expect(help.reload.filed_at).to be_nil
      RSpec::Mocks.space.proxy_for(GithubIssuesService).reset
    end

    it "takes a claim older than the timeout (a run that died) and finishes the step" do
      help = Help.create!(valid_attrs)
      help.update_columns(filing_claimed_at: (Help::CLAIM_TIMEOUT + 1.minute).ago)
      expect(help.file_issue).to be(true)
      expect(help.reload).to have_attributes(gh_issue_number: "111", filing_claimed_at: nil)
    end

    it "gives the claim back when the step fails or raises, so the next run can do it" do
      help = Help.create!(valid_attrs)
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue).and_return(false)
      expect(help.file_issue).to be(false)
      expect(help.reload.filing_claimed_at).to be_nil

      allow(ActionMailer).to receive(:deliver_all_later).and_raise(ActiveJob::EnqueueError, "queue down")
      expect { help.mail_copies }.to raise_error(ActiveJob::EnqueueError)
      expect(help.reload).to have_attributes(mailing_claimed_at: nil, mailed_at: nil)
    end
  end

  describe "steps done by another run",
           mutant_expression: ["Help", "Help#claim_step", "Help#record_owned", "Help#release", "Help#file_issue"] do
    it "counts a step another run finished after this row was loaded as done, and the request as finished" do
      help = Help.create!(valid_attrs)
      stale = Help.find(help.id)
      expect(help.file!).to be(true)
      expect_any_instance_of(GithubIssuesService).not_to receive(:create_issue)
      expect(ActionMailer).not_to receive(:deliver_all_later)
      expect(stale.file!).to be(true)
    end

    it "neither records nor gives back a claim that another run took over" do
      help = Help.create!(valid_attrs)
      later = 1.minute.from_now.floor(6)
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do
        Help.where(id: help.id).update_all(filing_claimed_at: later)
        { number: 9 }
      end
      allow(Rails.error).to receive(:report)
      help.file_issue
      expect(Help.find(help.id)).to have_attributes(filed_at: nil, gh_issue_number: nil, filing_claimed_at: later)
      expect(Rails.error).to have_received(:report)
        .with(an_instance_of(RuntimeError), handled: true, context: { help_id: help.id, step: "filed_at" }).once

      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do
        Help.where(id: help.id).update_all(filing_claimed_at: later + 1.second)
        false
      end
      Help.where(id: help.id).update_all(filing_claimed_at: nil)
      help.reload.file_issue
      expect(Help.find(help.id).filing_claimed_at).to eq(later + 1.second)
    end

    it "raises the step's own error when giving the claim back fails too, leaving the claim to time out" do
      help = Help.create!(valid_attrs)
      allow(ActionMailer).to receive(:deliver_all_later).and_raise(ActiveJob::EnqueueError, "queue down")
      allow(Help).to receive(:where).and_wrap_original do |original, *args, **kw|
        relation = original.call(*args, **kw)
        allow(relation).to receive(:update_all).and_raise(ActiveRecord::ConnectionNotEstablished, "db down") if kw.key?(:mailing_claimed_at)
        relation
      end
      expect(Rails.error).to receive(:report).with(
        an_instance_of(ActiveRecord::ConnectionNotEstablished), handled: true,
        context: { help_id: help.id, step_claim: :mailing_claimed_at }
      )
      expect { help.mail_copies }.to raise_error(ActiveJob::EnqueueError, "queue down")
      expect(Help.find(help.id)).to have_attributes(mailed_at: nil, mailing_claimed_at: be_present)
    end
  end

  describe "#file!" do
    it "mails, then files, and says whether the request is finished" do
      help = Help.create!(valid_attrs)
      order = []
      allow(ActionMailer).to receive(:deliver_all_later).and_wrap_original { |m, *a| order << :mail; m.call(*a) }
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) { order << :issue; { number: 4 } }
      expect(help.file!).to be(true)
      expect(order).to eq(%i[mail issue])
    end

    it "is not finished while another run holds the mails" do
      help = Help.create!(valid_attrs)
      help.update_columns(mailing_claimed_at: 1.minute.ago)
      expect(help.file!).to be(false)
      expect(help.filed_at).to be_present
    end

    it "is not finished while the issue is missing" do
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue).and_return(false)
      help = Help.create!(valid_attrs)
      expect(help.file!).to be(false)
      expect(help.mailed_at).to be_present
    end
  end

  describe ".compose and #submit" do
    let(:user) { create(:user, :regular_user, name: "Account Name", email: "account@example.test") }

    it "takes an app sender's name and email from the account, and keeps the typed ones on the web form" do
      expect(Help.compose(valid_attrs.except(:source), user: user, source: Help::APP))
        .to have_attributes(name: "Account Name", email: "account@example.test", user: user, source: "app")
      expect(Help.compose(valid_attrs.except(:source), user: user, source: Help::HELP_PAGE))
        .to have_attributes(name: "Pat", email: "pat@example.test", user: user, source: "help_page")
      expect(Help.compose(valid_attrs.except(:source), user: nil, source: Help::APP)).to have_attributes(name: "Pat", user: nil)
    end

    it "saves and queues the job, or saves and queues nothing when invalid" do
      help = Help.compose(valid_attrs.except(:source), user: nil, source: Help::APP)
      expect(help.submit).to be(true)
      expect(HelpFilingJob).to have_been_enqueued.with(help.id)
      expect(Help.compose(valid_attrs(subject: "short").except(:source), user: nil, source: Help::APP).submit).to be(false)
      expect(HelpFilingJob).to have_been_enqueued.exactly(:once)
    end

    it "still answers saved when the job cannot be queued" do
      allow(HelpFilingJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(Help.compose(valid_attrs.except(:source), user: nil, source: Help::APP).submit).to be(true)
    end
  end

  it "keeps a long subject, comments and app version in full" do
    help = Help.create!(valid_attrs(subject: "s" * 300, comments: "c" * 70_000, app_version: "v" * 80))
    expect(Help.find(help.id)).to have_attributes(subject: "s" * 300, app_version: "v" * 80)
    expect(Help.find(help.id).comments.to_plain_text.length).to eq(70_000)
  end

  it "bounds the GitHub title and body and says so, and leaves short text untouched",
     mutant_expression: ["Help", "Help#file_issue"] do
    seen = []
    allow_any_instance_of(GithubIssuesService).to receive(:create_issue) { |_s, **kw| seen << kw; { number: 1 } }
    Help.create!(valid_attrs(subject: "s" * 300, comments: "c" * 70_000)).file_issue
    Help.create!(valid_attrs).file_issue
    long, short = seen
    expect(long[:title].length).to be <= Help::ISSUE_TITLE_MAX
    expect(long[:title]).to end_with(Help::TRUNCATED_TITLE)
    expect(long[:body].length).to be <= Help::ISSUE_BODY_MAX
    expect(long[:body]).to end_with(Help::TRUNCATED_BODY)
    expect(short).to include(title: "A long enough subject", body: "Something broke")
  end

  it "does not check an account's own name and email as if they were typed" do
    user = create(:user, :regular_user)
    user.update_columns(name: "A")
    expect(Help.compose(valid_attrs.except(:source, :name, :email), user: user, source: Help::APP)).to be_valid
    expect(Help.compose(valid_attrs.except(:source).merge(name: "A"), user: user, source: Help::HELP_PAGE)).not_to be_valid
  end

  describe "bounded GitHub text", mutant_expression: ["Help", "Help#file_issue"] do
    def posted_title(subject)
      seen = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) { |_s, **kw| seen = kw; { number: 1 } }
      Help.create!(valid_attrs(subject: subject)).file_issue
      seen[:title]
    end

    let(:kept) { Help::ISSUE_TITLE_MAX - Help::TRUNCATED_TITLE.length }

    it "cuts a 400-character subject to the title limit, marked" do
      title = posted_title("s" * 400)
      expect(title).to eq("#{'s' * kept}#{Help::TRUNCATED_TITLE}")
    end

    ["@", "#", "GH-"].each do |token|
      it "leaves no live mention or reference when the cut falls right after #{token}" do
        filler = "a" * (kept - token.length)
        title = posted_title("#{filler}#{token}5abc#{'x' * 100}")
        expect(title).to start_with("#{filler}#{token}").and end_with(Help::TRUNCATED_TITLE)
        expect(title).not_to match(/@\w|#\w|GH-\d/i)
      end
    end

    it "cuts between whole characters of multibyte text" do
      title = posted_title("\u{1F600}" * 400)
      expect(title).to be_valid_encoding
      expect(title).to eq("#{"\u{1F600}" * kept}#{Help::TRUNCATED_TITLE}")
    end
  end

  it "limits a typed name and email to the API's lengths, in English and French" do
    long = Help.new(valid_attrs(name: "n" * 201, email: "#{'e' * 250}@x.io"))
    expect(I18n.with_locale(:en) { long.valid?; long.errors.full_messages })
      .to include("Name is too long (maximum is 200 characters)", "Email is too long (maximum is 254 characters)")
    expect(I18n.with_locale(:fr) { long.valid?; long.errors.full_messages })
      .to include(a_string_starting_with("Nom "), a_string_starting_with("Courriel "))
    expect(Help.new(valid_attrs(name: "n" * 200))).to be_valid
  end

  describe "#queue_filing" do
    it "queues the filing job" do
      help = Help.create!(valid_attrs)
      expect(help.queue_filing).to be(true)
      expect(HelpFilingJob).to have_been_enqueued.with(help.id)
    end

    it "answers false for a queue that cannot take the job and keeps the row unfinished" do
      help = Help.create!(valid_attrs)
      allow(HelpFilingJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(help.queue_filing).to be(false)
      expect(Help.unfinished).to include(help)
    end
  end

  describe "unfinished request scopes" do
    before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

    # Inserted directly: saving through the model validates the rich-text comments these scopes never read.
    def help(**attributes)
      defaults = { name: "Pat", email: "pat@example.test", subject: "A long enough subject", source: Help::APP,
                   resends: 0, created_at: Time.current, updated_at: Time.current }
      Help.find(Help.insert_all!([defaults.merge(attributes)]).first["id"])
    end

    it "finds the unfinished requests given up since a time" do
      given_up = help(resends: Help::MAX_RESENDS + 1, created_at: 2.days.ago)
      help(resends: Help::MAX_RESENDS + 1, created_at: 40.days.ago)
      help(resends: Help::MAX_RESENDS + 1, created_at: 2.days.ago, filed_at: 1.day.ago, mailed_at: 1.day.ago)
      help(resends: Help::MAX_RESENDS, created_at: 2.days.ago)

      expect(Help.given_up(since: 30.days.ago)).to contain_exactly(given_up)
    end

    it "finds the unfinished requests still being queued again past the resend delay" do
      stale = Help::RESEND_AFTER.ago - 1.minute
      retrying = help(resends: Help::MAX_RESENDS, created_at: stale, updated_at: stale)
      help(created_at: Help::RESEND_AFTER.ago + 1.minute)
      help(resends: Help::MAX_RESENDS + 1, created_at: 1.day.ago, updated_at: 1.day.ago)
      help(created_at: 1.day.ago, updated_at: 1.day.ago, filed_at: 1.hour.ago, mailed_at: 1.hour.ago)
      # Sent long ago, but its job is still at work: the row changed within the resend delay.
      help(created_at: 1.day.ago, updated_at: Help::RESEND_AFTER.ago + 1.minute)

      expect(Help.retrying).to contain_exactly(retrying)
    end
  end

  describe ".defang" do
    it "treats every occurrence, in any case of GH-, and only references" do
      text = "a & b < c < d > e > f & g @x @y #1 #2 GH-1 gh-2 XGH-3 GH-x @ #"
      expect(Help.defang(text)).to eq(
        "a &amp; b &lt; c &lt; d &gt; e &gt; f &amp; g @\u200Dx @\u200Dy " \
        "#\u200D1 #\u200D2 GH-\u200D1 gh-\u200D2 XGH-3 GH-x @ #"
      )
      expect(Help.defang(nil)).to eq("")
    end
  end

  describe ".queue_unfinished", mutant_expression: ["Help.queue_unfinished", "Help.claim_unfinished"] do
    before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

    # Inserted directly: saving through the model validates the rich-text comments the sweep never reads.
    def waiting(**attributes)
      defaults = { name: "Pat", email: "pat@example.test", subject: "A long enough subject", source: Help::APP,
                   resends: 0, created_at: 1.day.ago, updated_at: Help::RESEND_AFTER.ago - 1.minute }
      Help.find(Help.insert_all!([defaults.merge(attributes)]).first["id"])
    end

    def queued_ids
      enqueued_jobs.select { |job| job["job_class"] == "HelpFilingJob" }.map { |job| job["arguments"].first }
    end

    it "queues the waiting requests in id order, counts them and notes the resend" do
      due = [waiting, waiting(resends: Help::MAX_RESENDS - 1),
             waiting(filed_at: 1.day.ago), waiting(mailed_at: 1.day.ago)]
      store_rows_newest_first("helps")

      expect(Help.queue_unfinished).to eq(4)

      expect(queued_ids).to eq(due.map(&:id))
      expect(due.map { |help| help.reload.resends }).to eq([1, Help::MAX_RESENDS, 1, 1])
      expect(due.map(&:updated_at)).to all(eq(Time.current))
    end

    it "leaves finished, fresh, older kinds of and given up requests as they were" do
      others = [waiting(filed_at: 1.day.ago, mailed_at: 1.day.ago),
                waiting(updated_at: Help::RESEND_AFTER.ago + 1.minute),
                waiting(source: nil), waiting(resends: Help::MAX_RESENDS + 1)]
      before = others.map { |help| help.reload.attributes }

      expect(Help.queue_unfinished).to eq(0)

      expect(queued_ids).to eq([])
      expect(others.map { |help| help.reload.attributes }).to eq(before)
    end

    it "reports the ones claimed after the last resend, in id order, and queues none of them" do
      given_up = [waiting(resends: Help::MAX_RESENDS), waiting(resends: Help::MAX_RESENDS, filed_at: 1.day.ago)]
      store_rows_newest_first("helps")
      reported = []
      allow(Rails.error).to receive(:report) { |_error, context:, **| reported << context[:help_id] }

      expect(Help.queue_unfinished).to eq(0)

      expect(reported).to eq(given_up.map(&:id))
      expect(queued_ids).to eq([])
    end

    it "does not count a request the queue cannot take" do
      waiting
      allow(HelpFilingJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError, "queue down")
      allow(Rails.error).to receive(:report)

      expect(Help.queue_unfinished).to eq(0)
    end
  end

  describe "#report_given_up" do
    it "reports which steps were done" do
      help = Help.create!(valid_attrs)
      message = "Help request was not filed and mailed after #{Help::MAX_RESENDS} resends"
      reports = []
      allow(Rails.error).to receive(:report) { |error, **options| reports << [error.class, error.message, options] }

      help.report_given_up
      help.filed_at = Time.current
      help.report_given_up
      help.filed_at = nil
      help.mailed_at = Time.current
      help.report_given_up

      states = [[false, false], [true, false], [false, true]]
      expect(reports).to eq(
        states.map do |filed, mailed|
          [RuntimeError, message, { handled: true, context: { help_id: help.id, filed: filed, mailed: mailed } }]
        end
      )
    end
  end

  describe "#queue_filing" do
    it "reports a queue that cannot take the job, naming the job and the request" do
      help = Help.create!(valid_attrs)
      allow(HelpFilingJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError, "queue down")
      expect(Rails.error).to receive(:report).with(
        an_instance_of(ActiveJob::EnqueueError), handled: true, context: { job: "HelpFilingJob", help_id: help.id }
      )

      help.queue_filing
    end
  end

  describe "#mails", mutant_expression: ["Help#mails", "Help#account_mail_options"] do
    let(:user) do
      create(:user, :regular_user, name: "Account Owner", username: "accountowner", email: "owner@example.test")
    end

    before { ActionMailer::Base.deliveries.clear }

    def mailed(**attributes)
      help = Help.create!(valid_attrs(comments: "The laser cutter is off", app_version: "2.4.1", **attributes))
      perform_enqueued_jobs { help.mail_copies }
      ActionMailer::Base.deliveries.each { |mail| expect(mail.body.decoded).not_to include("trix-content") }
    end

    def text_of(mail) = mail.body.decoded

    it "sends a guest's request to the team, answerable at the typed address" do
      team, *rest = mailed(source: Help::HELP_PAGE, type_of_request: "Other")

      expect(rest).to be_empty
      expect(team).to have_attributes(to: ["uottawa.makerepo@gmail.com"], reply_to: ["pat@example.test"],
                                      subject: "Issue Report | A long enough subject")
      expect(text_of(team)).to include("submitted through the MakerRepo help page.", "<b>Pat</b>", "pat@example.test",
                                       "The laser cutter is off", "Type of request: Other", "App Version: 2.4.1")
    end

    it "names the app as the origin of an app request" do
      team, = mailed
      expect(text_of(team)).to include("submitted through the MakerRepo app.")
      expect(text_of(team)).not_to include("Type of request")
    end

    it "sends a signed-in sender a copy at the account's address, with the account and the contact address shown" do
      team, own = mailed(user: user, source: Help::HELP_PAGE, share_email: true, type_of_request: "Other")

      expect([team.to, own.to]).to eq([["uottawa.makerepo@gmail.com"], ["owner@example.test"]])
      [team, own].each do |mail|
        expect(mail.subject).to include("A long enough subject")
        expect(text_of(mail)).to include("Pat", "The laser cutter is off", "2.4.1", "Account Owner", "accountowner",
                                         "owner@example.test", "pat@example.test",
                                         I18n.t("help.show.request_types.other"))
      end
    end

    it "leaves out the account for an app request, and the contact address when it is not shared" do
      team, own = mailed(user: user, share_email: false)

      [team, own].each do |mail|
        expect(text_of(mail)).to include("Pat", "The laser cutter is off")
        expect(text_of(mail)).not_to include("accountowner", "pat@example.test")
      end
    end
  end

  describe "#claim_step" do
    it "claims its own request only, at the microsecond" do
      other = Help.create!(valid_attrs)
      help = Help.create!(valid_attrs)
      claims = nil
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do
        claims = [help, other].map { |request| Help.find(request.id).filing_claimed_at }
        { number: 5 }
      end
      travel_to(Time.zone.parse("2026-11-18 12:00:00.123456"), with_usec: true) do
        expect(help.file_issue).to be(true)
        expect(claims).to eq([Time.current, nil])
      end
    end
  end

  describe "#record_owned" do
    it "stores the issue and the time on the row and on the record" do
      help = Help.create!(valid_attrs)
      help.update_columns(updated_at: 1.day.ago)
      now = Time.zone.parse("2026-11-18 12:00")
      expect(Rails.error).not_to receive(:report)

      travel_to(now) { help.file_issue }

      expect(help).to have_attributes(gh_issue_number: "111", filed_at: now)
      expect(Help.find(help.id)).to have_attributes(updated_at: now, filed_at: now, filing_claimed_at: nil)
    end

    it "reports a step done after its claim was taken over" do
      help = Help.create!(valid_attrs)
      allow_any_instance_of(GithubIssuesService).to receive(:create_issue) do
        Help.where(id: help.id).update_all(filing_claimed_at: 1.minute.from_now)
        { number: 9 }
      end
      expect(Rails.error).to receive(:report).with(
        having_attributes(class: RuntimeError, message: "Help request step was done after its claim was taken over"),
        handled: true, context: { help_id: help.id, step: "filed_at" }
      )

      help.file_issue
    end
  end
end
