require "rails_helper"

RSpec.describe JobOrder, type: :model do
  # The boot-time JobStatus constants resolve against a reference DB; seed the
  # migration-shipped rows and repoint the constants so model behavior matches
  # any deployed environment (same pattern as spec/support/job_orders_spec_helpers.rb).
  include JobOrderSpecHelpers

  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user).without_validating_presence }
    end

    context "belongs_to" do
      it { should have_many(:job_tasks).dependent(:destroy) }
      it { should have_many(:job_order_statuses) }
    end
  end

  describe "assigned staff" do
    let(:order) { create(:job_order, user: create(:user, :regular_user)) }

    it "accepts a staff member or an admin, and no assignee" do
      expect(order.update(assigned_staff: create(:user, :staff))).to be(true)
      expect(order.update(assigned_staff: create(:user, :admin))).to be(true)
      expect(order.update(assigned_staff: nil)).to be(true)
    end

    it "refuses a user who is not staff" do
      expect(order.update(assigned_staff: create(:user, :regular_user))).to be(false)
      expect(order.errors[:assigned_staff]).to eq([I18n.t("job_orders.alerts.assign_staff_not_staff")])
    end

    it "refuses a deleted staff member" do
      gone = create(:user, :staff)
      gone.update_columns(deleted: true)
      expect(order.update(assigned_staff_id: gone.id)).to be(false)
    end

    it "stays editable for other fields when the assignee has since stopped being staff" do
      order.update!(assigned_staff: create(:user, :staff))
      order.assigned_staff.update_columns(role: "regular_user")
      expect(order.reload.update(user_comments: "changed")).to be(true)
    end
  end

  describe "#total_price" do
    before { seed_job_types! }

    it "sums task quotes (price + service_price * service_quantity), quote options and line items" do
      order = create(:job_order, user: create(:user, :regular_user))
      priced_task = order.job_tasks.create!(title: "Task #1")
      priced_task.build_job_task_quote(price: 10, service_price: 3, service_quantity: 2).save!
      priced_task.reload.job_task_quote.job_task_quote_options
                 .create!(job_option: JobOption.create!(name: "Supports removal", fee: 2), price: 4)
      # A task WITHOUT a quote contributes nothing (skipped by the loop).
      order.job_tasks.create!(title: "Task #2")
      order.job_quote_line_items.create!(description: "Expedited SLA resin", price: 5)

      expect(order.reload.total_price).to eq(25.0)
    end

    it "is 0 for an order without any quotes" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.job_tasks.create!(title: "Task #1")
      expect(order.total_price).to eq(0)
    end
  end

  describe "the latest status (the highest status row id)",
           mutant_expression: ["JobOrder", "JobOrder#latest_status", "JobOrder#current_status"] do
    before { seed_job_statuses! }

    let(:owner) { create(:user, :regular_user) }
    # COMPLETED, then DRAFT: the latest is DRAFT (the highest id), however created_at and the array order say otherwise
    let(:order) do
      create(:job_order, user: owner).tap do |o|
        o.job_order_statuses.create!(job_status: JobStatus.completed, user: owner)
        o.job_order_statuses.create!(job_status: JobStatus.draft, user: owner)
        o.job_order_statuses.order(:id).first.update_columns(created_at: 1.day.from_now)
      end
    end

    def preloaded_in_reverse(order)
      JobOrder.includes(:job_order_statuses).find(order.id).tap do |o|
        o.association(:job_order_statuses).target.reverse! # a preload in no particular order
      end
    end

    it "is the same for every reader, whatever order a preload came in" do
      loaded = preloaded_in_reverse(order)
      newest_first = order.job_order_statuses.reorder(id: :desc).to_a
      highest = newest_first.first

      expect(loaded.job_order_statuses.map(&:id)).to eq(newest_first.map(&:id)) # not in id order
      expect(loaded.latest_status).to eq(highest)
      expect(loaded.latest_status.job_status_id).to eq(JobStatus.draft.id)
      expect(loaded.latest_status.job_status_id).to eq(JobOrder.where(id: order.id).pick(Arel.sql(JobOrder::LATEST_STATUS_ID_SQL)))
      expect(loaded.task_edits_offered_to?(owner)).to be(true)
      expect(order.reload.latest_status).to eq(highest) # unloaded: one query, the same row
    end

    it "preloads only the newest status row per order, and #latest_status reads it" do
      other = create(:job_order, user: owner)
      other.job_order_statuses.create!(job_status: JobStatus.draft, user: owner)
      order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner)
      orders = JobOrder.where(id: [order.id, other.id]).includes(latest_job_order_status: :job_status).to_a

      expect(orders.map { |o| o.latest_job_order_status.id }.sort)
        .to eq([order, other].map { |o| o.job_order_statuses.reorder(id: :desc).first.id }.sort)
      statuses = orders.index_by(&:id).transform_values { |o| o.latest_status.job_status }
      expect(statuses).to eq(order.id => JobStatus.staff_approval, other.id => JobStatus.draft)
      expect(orders.first.job_order_statuses).not_to be_loaded
    end

    it "has no latest_status_id reader (the SQL is the batch rule, #latest_status the instance rule)" do
      expect(order).not_to respond_to(:latest_status_id)
    end

    it "sorts a row built on a loaded association (no id yet) after the persisted ones, like .last, without raising" do
      loaded = JobOrder.includes(:job_order_statuses).find(order.id)
      built = loaded.job_order_statuses.build(job_status: JobStatus.staff_approval, user: owner)

      expect(loaded.job_order_statuses).to be_loaded
      expect { loaded.task_edits_offered_to?(owner) }.not_to raise_error
      expect(loaded.latest_status).to equal(built)
      expect(loaded.latest_status).to equal(loaded.job_order_statuses.last)
      expect(loaded.task_edits_offered_to?(owner)).to be(true) # STAFF_APPROVAL
      expect(loaded.job_order_statuses.build(job_status: JobStatus.completed, user: owner)).to equal(loaded.latest_status)
    end

    it "orders the association by id" do
      expect(JobOrder.includes(:job_order_statuses).find(order.id).job_order_statuses.map(&:id)).to eq(order.job_order_statuses.pluck(:id).sort)
    end

    it "is what .without_drafts decides on, when created_at and id disagree or tie" do
      expect(JobOrder.without_drafts).not_to include(order) # created_at says COMPLETED is latest, the id says DRAFT

      tied = create(:job_order, user: owner)
      now = whole_second_now
      tied.job_order_statuses.create!(job_status: JobStatus.completed, user: owner, created_at: now)
      tied.job_order_statuses.create!(job_status: JobStatus.draft, user: owner, created_at: now)
      expect(JobOrder.without_drafts).not_to include(tied)

      moved_on = create(:job_order, user: owner)
      moved_on.job_order_statuses.create!(job_status: JobStatus.draft, user: owner, created_at: now)
      moved_on.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner, created_at: now)
      expect(JobOrder.without_drafts).to include(moved_on)
      expect(JobOrder.without_drafts.where(id: moved_on.id).to_a).to eq([moved_on]) # one row per order
      expect(JobOrder.without_drafts).not_to include(create(:job_order, user: owner)) # no status at all
    end

    # The status preload is built only to hold the rows in reverse order (checkout_link never reads it), which Bullet reports as unused.
    it "keeps checkout_link's fast path from serving a draft when the highest-id status is not COMPLETED", skip_bullet: true do
      shopify = stub_shopify_admin!
      loaded = preloaded_in_reverse(order) # COMPLETED is the LAST element of the array, DRAFT the highest id
      allow(loaded).to receive(:draft_order_current?).and_return(true)

      result = loaded.checkout_link

      expect(shopify.calls).to be_empty
      expect(result.value).to be_nil
    end
  end

  describe "scope .without_drafts" do
    before { seed_job_statuses! }

    def order_in(*keys)
      create(:job_order, user: create(:user, :regular_user)).tap do |order|
        keys.each { |key| order.job_order_statuses.create!(job_status: JobStatus.public_send(key), user: order.user) }
      end
    end

    it "excludes a Draft order and an order without any status, and includes every non-draft order" do
      draft = order_in(:draft)
      without_status = create(:job_order)
      others = %i[staff_approval user_approval sent_reminder waiting_processed being_processed completed paid
                  picked_up declined].map { |key| order_in(key) }

      result = JobOrder.without_drafts
      expect(result).not_to include(draft, without_status)
      expect(result).to match_array(others)
    end

    it "excludes a deleted order whatever its latest status" do
      kept = order_in(:staff_approval)
      deleted = order_in(:staff_approval)
      deleted.update!(is_deleted: true)

      expect(JobOrder.without_drafts).to include(kept)
      expect(JobOrder.without_drafts).not_to include(deleted)
    end

    it "is one query however many orders there are (no query per order)" do
      3.times { order_in(:staff_approval) }
      JobStatus.draft # memoized: not part of the scope's own cost
      statements = count_queries(cached: true) { JobOrder.without_drafts.to_a }

      expect(statements).to eq(1)
    end

    it "raises JobStatus::Missing, instead of excluding nothing, when Draft is not seeded" do
      JobStatus.where(name: "Draft").destroy_all
      JobStatus.reset_lookup_cache!

      expect { JobOrder.without_drafts }.to raise_error(JobStatus::Missing, /Draft/)
    end

    it "includes orders whose LATEST status row is not Draft" do
      submitted = create(:job_order, user: create(:user, :regular_user))
      travel(5.minutes) do
        submitted.job_order_statuses.create!(job_status: JobStatus.draft, user: submitted.user)
      end
      travel(6.minutes) do
        submitted.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: submitted.user)
      end

      expect(JobOrder.without_drafts).to include(submitted)
    end

    it "excludes orders whose latest status is Draft (decided by MAX(created_at), not by presence)" do
      draft_last = create(:job_order, user: create(:user, :regular_user))
      travel(5.minutes) do
        draft_last.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: draft_last.user)
      end
      travel(6.minutes) do
        draft_last.job_order_statuses.create!(job_status: JobStatus.draft, user: draft_last.user)
      end

      expect(JobOrder.without_drafts).not_to include(draft_last)
    end

    it "leaves out soft-deleted orders" do
      submitted = create(:job_order, user: create(:user, :regular_user), is_deleted: true)
      travel(5.minutes) do
        submitted.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: submitted.user)
      end
      expect(JobOrder.without_drafts).not_to include(submitted)
    end
  end

  describe ".editable_status? / .money_taken_status? / .quoted_status?" do
    before { seed_job_statuses! }

    it "allows editing in Draft and Staff-Pending states only" do
      expect(JobOrder.editable_status?(JobStatus.draft)).to be(true)
      expect(JobOrder.editable_status?(JobStatus.staff_approval)).to be(true)
      expect(JobOrder.editable_status?(JobStatus.completed)).to be(false)
    end

    it "are false for no status (an order without a status row is real data)" do
      expect(JobOrder.editable_status?(nil)).to be(false)
      expect(JobOrder.money_taken_status?(nil)).to be(false)
      expect(JobOrder.quoted_status?(nil)).to be(false)
    end
  end

  describe "#save_with_prefixed_file_names",
           mutant_expression: ["JobOrder#save_with_prefixed_file_names", "JobOrder#prefix_file_names",
                               "PrefixedFileNames#prefix_blob_names"] do
    let(:user) { create(:user, :regular_user) }

    def new_order_with_file
      build(:job_order, user: user).tap { |order| order.user_files.attach(FilesTestHelper.stl) }
    end

    it "saves a new order and stores its files under the order id, answering true" do
      order = new_order_with_file

      expect(order.save_with_prefixed_file_names).to be(true)

      expect(order).to be_persisted
      expect(order.reload.user_files.map { |file| file.filename.to_s }).to eq(["#{order.id}_test.stl"])
    end

    it "answers false with the errors on the order and stores nothing when the order is invalid" do
      order = new_order_with_file
      order.user_files.attach(FilesTestHelper.mp4)

      expect(order.save_with_prefixed_file_names).to be(false)

      expect([JobOrder.count, ActiveStorage::Attachment.count]).to eq([0, 0])
      expect(order.errors).to be_present
    end

    # A rename cannot be made to fail with real data once the order is saved, so the failure is raised at the
    # rename: the order and its files must not be kept.
    it "keeps no order and no file when a file cannot be renamed" do
      order = new_order_with_file
      allow(order).to receive(:prefix_file_names).and_raise(ActiveRecord::RecordNotSaved, "rename refused")

      expect { order.save_with_prefixed_file_names }.to raise_error(ActiveRecord::RecordNotSaved)

      expect([JobOrder.count, ActiveStorage::Attachment.count]).to eq([0, 0])
    end
  end

  describe "#prefix_file_names",
           mutant_expression: ["PrefixedFileNames#prefix_blob_names", "JobOrder#prefix_file_names"] do
    it "prefixes stored user file blobs with the order id, twice-save safe" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.update!(user_files: [FilesTestHelper.stl])
      expect(order.user_files.first.filename.to_s).to eq("test.stl")
      order.prefix_file_names

      blob = order.user_files.first
      expect(blob.reload.filename.to_s).to eq("#{order.id}_test.stl")

      order.prefix_file_names
      expect(order.user_files.first.reload.filename.to_s).to eq("#{order.id}_test.stl")
    end

    it "prefixes a file whose name merely begins with the order id digits" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.update!(user_files: [FilesTestHelper.stl])
      order.user_files.first.blob.update!(filename: "#{order.id}abc.stl")
      order.prefix_file_names
      expect(order.reload.user_files.first.filename.to_s).to eq("#{order.id}_#{order.id}abc.stl")
    end

    it "renames the files that still need it after one that already carries the prefix" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.update!(user_files: [FilesTestHelper.stl, FilesTestHelper.stl])
      order.user_files.first.blob.update!(filename: "#{order.id}_first.stl")
      order.user_files.second.blob.update!(filename: "second.stl")

      order.prefix_file_names

      expect(order.reload.user_files.map { |file| file.filename.to_s }.sort)
        .to eq(["#{order.id}_first.stl", "#{order.id}_second.stl"])
    end

    # Names already prefixed, so only the reads are counted: they must not grow with the number of files.
    it "reads the files of an order in as many queries for three files as for one" do
      counts = [1, 3].map do |files|
        order = create(:job_order, user: create(:user, :regular_user))
        order.update!(user_files: Array.new(files) { FilesTestHelper.stl })
        order.prefix_file_names
        fresh = JobOrder.find(order.id)
        count_queries(ignore: %w[SCHEMA]) { fresh.prefix_file_names }
      end

      expect(counts.last).to eq(counts.first)
    end

    it "prefixes staff files the same way" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.update!(staff_files: [FilesTestHelper.stl])
      order.prefix_file_names
      expect(order.reload.staff_files.first.filename.to_s).to eq("#{order.id}_test.stl")
    end

    # Names already prefixed, so nothing is renamed (a rename is one write per file): only the reads are counted.
    it "reads the files of three tasks and their options in as many queries as for one" do
      option = create(:job_option)
      orders = [1, 3].map do |count|
        create(:job_order, user: create(:user, :regular_user)).tap do |job_order|
          job_order.update!(user_files: [FilesTestHelper.stl])
          count.times do |i|
            task = job_order.job_tasks.create!(title: "Task #{i}", user_files: [FilesTestHelper.stl],
                                               staff_files: [FilesTestHelper.png])
            task.job_task_options.create!(job_option: option, option_file: FilesTestHelper.pdf)
          end
          job_order.prefix_file_names
        end
      end
      queries = lambda do |job_order|
        fresh = JobOrder.find(job_order.id)
        count_queries(ignore: %w[SCHEMA]) { fresh.prefix_file_names }
      end

      expect(queries.call(orders[1])).to eq(queries.call(orders[0]))
      task_names = orders[1].job_tasks.map { |task| task.reload.user_files.map { |file| file.filename.to_s } }
      expect(task_names).to eq([["#{orders[1].id}_#{FilesTestHelper.stl_name}"]] * 3)
    end
  end

  describe "file content validations" do
    it "accepts STL (binary) and PNG uploads for user_files and staff_files" do
      order = build(:job_order, user: create(:user, :regular_user))
      order.user_files = [FilesTestHelper.stl, FilesTestHelper.png]
      expect(order).to be_valid
    end

    it "rejects other content types (mp4) with the shipped copy" do
      order = build(:job_order, user: create(:user, :regular_user))
      order.user_files = [FilesTestHelper.mp4]
      expect(order).not_to be_valid
      expect(order.errors[:user_files].first).to start_with("file should be one of")
    end
  end

  # Task-level expedition is a DIFFERENT mechanism (used by the submitted mail),
  # substring-matched on the option name.
  describe "#expedited?" do
    it "is true when any task option's name contains 'Expedited'" do
      order = create(:job_order, user: create(:user, :regular_user))
      task = order.job_tasks.create!(title: "Task #1")
      option = JobOption.create!(name: "Expedited Resin", fee: 2)
      task.job_task_options.create!(job_option: option)

      expect(order.reload.expedited?).to be(true)
    end

    it "is false otherwise" do
      order = create(:job_order, user: create(:user, :regular_user))
      order.job_tasks.create!(title: "Task #1")
      expect(order.reload.expedited?).to be(false)
    end

    it "gives the ids of the expedited orders among many in one query" do
      option = JobOption.create!(name: "Expedited Resin", fee: 2)
      plain = JobOption.create!(name: "Polish", fee: 1)
      fast, slow, bare = create_list(:job_order, 3, user: create(:user, :regular_user))
      2.times { |n| fast.job_tasks.create!(title: "Task #{n}").job_task_options.create!(job_option: option) }
      slow.job_tasks.create!(title: "Task #1").job_task_options.create!(job_option: plain)
      other = create(:job_order, user: create(:user, :regular_user))
      other.job_tasks.create!(title: "Task #1").job_task_options.create!(job_option: option)

      ids = nil
      expect(count_queries { ids = JobOrder.expedited_ids([fast, slow, bare]) }).to eq(1)
      expect(ids).to eq(Set[fast.id])
    end
  end

  describe "#total_price with nil prices" do
    before { seed_job_types! }

    it "treats a nil service_price / service_quantity as zero" do
      order = create(:job_order, user: create(:user, :regular_user))
      task = order.job_tasks.create!(title: "Task #1")
      task.build_job_task_quote(price: 10).save!

      expect(order.reload.total_price).to eq(10)
    end

    it "cannot hold a nil option price (validated), so the nil-safe `|| 0` branch is unreachable" do
      order = create(:job_order, user: create(:user, :regular_user))
      quote = order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 10).tap(&:save!)
      option = quote.job_task_quote_options.build(job_option: JobOption.create!(name: "Polish", fee: 1), price: nil)
      expect(option).not_to be_valid
      expect(option.errors[:price]).to eq(["is not a number"])
    end
  end

  describe "destroy" do
    it "JobOrder#destroy removes the order" do
      order = create(:job_order, user: create(:user, :regular_user))
      expect { order.destroy }.not_to raise_error
      expect(described_class.exists?(order.id)).to be(false)
    end

    it "User#destroy removes a user who owns an order" do
      user = create(:user, :regular_user)
      create(:job_order, user: user)
      expect { user.destroy }.not_to raise_error
      expect(User.exists?(user.id)).to be(false)
    end
  end

  describe "destroy of a user without orders" do
    it "User#destroy works for a user without job orders" do
      user = create(:user, :regular_user)
      expect { user.destroy }.not_to raise_error
      expect(User.exists?(user.id)).to be(false)
    end
  end

  describe "Shopify draft order helpers (GraphQL client stubbed at the boundary)",
           mutant_expression: ["JobOrder",
                               "JobOrder#quote_fingerprint",
                               "JobOrder#quote_snapshot",
                               "JobOrder#total_price",
                               "JobOrder#parts_charged?",
                               "JobOrder#quote_lines",
                               "JobOrder#task_quote_lines",
                               "JobOrder.money_string",
                               "JobOrder#checkout_link",
                               "JobOrder#serve_checkout_link",
                               "JobOrder#current_draft_link",
                               "JobOrder#locked_checkout_link",
                               "JobOrder#checkout_link_under_lock",
                               "JobOrder#retire_unusable_draft",
                               "JobOrder#create_draft_order_keeping_id",
                               "JobOrder#locked_operation",
                               "JobOrder#service_price_refusal"] do
    before { seed_job_types! }

    let!(:shopify) { stub_shopify_admin!.tap { |fake| fake.invoice_url = "https://pay.example/inv-1" } }
    # /pay only serves COMPLETED orders, and checkout_link re-checks that under the row lock
    let(:order) { make_job_order!(owner: create(:user, :regular_user), status_key: :completed) }

    def quoted_task!(title, price:, service_price:, service_quantity:)
      order.job_tasks.create!(title: title).tap do |task|
        task.build_job_task_quote(price: price, service_price: service_price,
                                  service_quantity: service_quantity).save!
      end
    end

    describe "#shopify_draft_order_line_items" do
      it "builds a fee line per task, a parts line only when price and quantity are positive, option lines and a line-item total" do
        task = quoted_task!("Task #1", price: 20, service_price: 3, service_quantity: 2)
        task.job_task_quote.job_task_quote_options.create!(job_option: JobOption.create!(name: "Polish", fee: 1), price: 4)
        quoted_task!("Task #2", price: 5, service_price: 0, service_quantity: 0)
        order.job_quote_line_items.create!(description: "Rush", price: 2.5)

        lines = order.reload.send(:shopify_draft_order_line_items)
        expect(lines.map { |l| [l[:title], l[:originalUnitPriceWithCurrency][:amount]] }).to eq([
          ["Task #1 Service Fee", 20], ["Task #1 Parts Fee", 6], ["Task #1 Polish", 4],
          ["Task #2 Service Fee", 5], ["Line Items Total", BigDecimal("2.5")]
        ])
        expect(lines.map { |l| l[:quantity] }.uniq).to eq([1])
        expect(lines.map { |l| l[:originalUnitPriceWithCurrency][:currencyCode] }.uniq).to eq(["CAD"])
      end

      it "titles option lines with the English option name whatever the page language" do
        task = quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        polish = JobOption.create!(name: "Polish", name_fr: "Polissage", fee: 1)
        task.job_task_quote.job_task_quote_options.create!(job_option: polish, price: 4)

        titles = I18n.with_locale(:fr) { order.reload.send(:shopify_draft_order_line_items).map { |l| l[:title] } }
        expect(titles).to eq(["Task #1 Service Fee", "Task #1 Polish", "Line Items Total"])
      end

      it "skips tasks without a quote" do
        order.job_tasks.create!(title: "Unquoted")
        expect(order.send(:shopify_draft_order_line_items).map { |l| l[:title] }).to eq(["Line Items Total"])
      end

      # nil service_price / quantity count as 0 (no parts line).
      it "treats a nil service_price as 0 (no parts fee line) instead of raising" do
        order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 10).save!
        titles = order.reload.shopify_draft_order_line_items.map { |l| l[:title] }
        expect(titles).to eq(["Task #1 Service Fee", "Line Items Total"])
      end
    end

    describe "#checkout_link" do
      it "creates the draft order once, stores its id and returns the invoice url" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)

        expect(order.reload.checkout_link.value).to eq("https://pay.example/inv-1")
        expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(shopify.calls.map { |c| c[:query][/\b(draftOrderCreate|getDraftOrder)\b/] })
          .to eq(%w[draftOrderCreate getDraftOrder])
        created = shopify.calls.first[:variables][:input]
        expect(created[:tags]).to eq(["makerepo_test_job_order", "job_order:#{order.id}"])
        expect(created[:metafields]).to eq([{ namespace: "makerepo", key: "job_order_db_reference",
                                              value: order.id.to_s, type: "number_integer" }])
      end

      # the draft remembers the line items it was built from. While they match it is only
      # fetched; once they change it is never served again (the order goes back to staff, see
      # spec/requests/job_orders_pay_fingerprint_request_spec.rb).
      it "stores a fingerprint with the id, then only fetches the draft while the line items still match" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        order.reload.checkout_link
        expect(order.reload.shopify_draft_order_fingerprint)
          .to eq(described_class.find(order.id).quote_fingerprint)
        shopify.calls.clear

        expect(order.reload.checkout_link.value).to eq("https://pay.example/inv-1")
        expect(shopify.calls.map { |c| c[:query][/\b(draftOrderCreate|getDraftOrder)\b/] }).to eq(%w[getDraftOrder])
      end

      it "does not serve the draft once the line items changed behind it" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        order.reload.checkout_link
        order.reload.job_tasks.first.job_task_quote.update!(price: 99)

        expect(order.reload.checkout_link.value).to be_nil
        expect(order.reload.shopify_draft_order_id).to be_nil
        expect(order.job_order_statuses.last.reason).to eq("invoice_mismatch")
      end

      it "fingerprints amounts by value at 2 decimals: 29.99 and 29.990 match, 29.98 does not" do
        quote = quoted_task!("Task #1", price: 29.99, service_price: 0, service_quantity: 0).job_task_quote
        before = described_class.find(order.id).quote_fingerprint
        quote.update!(price: BigDecimal("29.990"))
        expect(described_class.find(order.id).quote_fingerprint).to eq(before)
        quote.update!(price: 29.98)
        expect(described_class.find(order.id).quote_fingerprint).not_to eq(before)
        expect(described_class.money_string(nil)).to eq("0.00")
      end

      # Round 2 review 7: two plain includes-based snapshots, both dropped by reload
      it "reload drops both quote snapshots (total, fingerprint and draft lines all re-read)" do
        option = JobOption.create!(name: "Polish", fee: 1)
        quote = quoted_task!("Task #1", price: 10, service_price: 0, service_quantity: 0).job_task_quote
        quote.job_task_quote_options.create!(job_option: option, price: 3)
        order.reload
        fingerprint = order.quote_fingerprint
        expect(order.total_price).to eq(13)
        expect(order.shopify_draft_order_line_items.map { |l| l[:title] }).to include("Task #1 Polish")

        JobTaskQuote.where(id: quote.id).update_all(price: 20)
        JobOption.where(id: option.id).update_all(name: "Wax")
        expect(order.total_price).to eq(13) # memoized within the request

        order.reload
        expect(order.total_price).to eq(23)
        expect(order.quote_fingerprint).not_to eq(fingerprint)
        expect(order.shopify_draft_order_line_items.map { |l| l[:title] }).to include("Task #1 Wax")
      end

      # Round 3 review 6: ONE snapshot per request, so the total, the fingerprint and the draft lines cannot disagree
      it "loads the tasks once for the total, the fingerprint and the draft lines" do
        option = JobOption.create!(name: "Polish", fee: 1)
        quote = quoted_task!("Task #1", price: 10, service_price: 0, service_quantity: 0).job_task_quote
        quote.job_task_quote_options.create!(job_option: option, price: 3)
        order.reload

        task_loads = capture_queries(ignore: [], cached: true) do
          order.total_price
          order.quote_fingerprint
          order.shopify_draft_order_line_items
          order.total_price
        end.grep(/\ASELECT\b.*FROM "job_tasks"/m)

        expect(task_loads.size).to eq(1)
      end

      it "does not fingerprint display titles: renaming a task or an option leaves it unchanged" do
        option = JobOption.create!(name: "Polish", fee: 1)
        quote = quoted_task!("Task #1", price: 10, service_price: 0, service_quantity: 0).job_task_quote
        quote.job_task_quote_options.create!(job_option: option, price: 3)
        before = described_class.find(order.id).quote_fingerprint
        option.update!(name: "Polish (premium)")
        order.job_tasks.first.update!(title: "Renamed")
        expect(described_class.find(order.id).quote_fingerprint).to eq(before)
      end

      # The fingerprint reads, per task: id, the quote's price, service_price x service_quantity and each quote
      # option's job_option_id and price; plus each line item's id and price. It sorts them, so the order the
      # associations are loaded in is not part of it. Load order is forced here (not left to Postgres, which does
      # not guarantee one): the same rows are handed over in reversed order at every level.
      describe "#quote_fingerprint load order" do
        let(:options) { [JobOption.create!(name: "Polish", fee: 1), JobOption.create!(name: "Sand", fee: 1)] }

        before do
          3.times do |i|
            quote = quoted_task!("Task ##{i + 1}", price: 10 + i, service_price: 2, service_quantity: 3).job_task_quote
            options.each_with_index { |o, j| quote.job_task_quote_options.create!(job_option: o, price: j + 1) }
          end
          order.job_quote_line_items.create!(description: "Rush", price: 2.5)
          order.job_quote_line_items.create!(description: "Setup", price: 1.25)
        end

        def snapshot_for(order_id, reverse:)
          fresh = described_class.find(order_id)
          tasks = fresh.job_tasks.includes(job_task_quote: :job_task_quote_options).reorder(:id).to_a
          items = fresh.job_quote_line_items.reorder(:id).to_a
          if reverse
            tasks.reverse!
            items.reverse!
            tasks.each do |task|
              assoc = task.job_task_quote.association(:job_task_quote_options)
              assoc.target = assoc.target.reverse
              assoc.loaded!
            end
          end
          [fresh, described_class::QuoteSnapshot.new(tasks: tasks, line_items: items)]
        end

        it "is the same for tasks, quote options and line items loaded in reversed order" do
          fresh, forward = snapshot_for(order.id, reverse: false)
          _, backward = snapshot_for(order.id, reverse: true)
          expect(backward.tasks.map(&:id)).to eq(forward.tasks.map(&:id).reverse)
          expect(backward.line_items.map(&:id)).to eq(forward.line_items.map(&:id).reverse)
          expect(backward.tasks.first.job_task_quote.job_task_quote_options.map(&:id))
            .to eq(forward.tasks.last.job_task_quote.job_task_quote_options.map(&:id).reverse)

          expect(fresh.quote_fingerprint(backward)).to eq(fresh.quote_fingerprint(forward))
        end

        it "changes when one amount changes (so the comparison above is not vacuous)" do
          fresh, forward = snapshot_for(order.id, reverse: false)
          before = fresh.quote_fingerprint(forward)
          order.job_quote_line_items.first.update!(price: 9.99)
          fresh, changed = snapshot_for(order.id, reverse: true)
          expect(fresh.quote_fingerprint(changed)).not_to eq(before)
        end
      end

      it "raises a network error from the concern when Shopify answers with a non-200 while creating" do
        shopify.status = 502
        expect { order.send(:shopify_draft_order) }.to raise_error(RuntimeError, /Network error: Received HTTP 502/)
      end

      it "raises from the concern when Shopify returns user errors" do
        shopify.user_errors = [{ "field" => "x", "message" => "Bad line item" }]
        expect { order.send(:shopify_draft_order) }.to raise_error(RuntimeError, /Shopify Draft Order Creation Failed: 1 user error\(s\) on x/)
      end

      it "checkout_link reports and returns nil instead of raising when creation fails" do
        shopify.status = 502
        expect(Rails.error).to receive(:report).with(an_instance_of(JobOrder::StaleDraftOrderError), hash_including(handled: true))
        expect(order.checkout_link.value).to be_nil
      end

      it "serves a current draft from the locked path when the caller's status skips the lock-free read" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        order.reload.checkout_link
        shopify.calls.clear

        expect(order.reload.checkout_link(JobStatus.staff_approval).value).to eq("https://pay.example/inv-1")
        expect(shopify.calls.map { |c| c[:query][/\b(draftOrder\w+|getDraftOrder)\b/] }).to eq(%w[getDraftOrder])
        expect(order.job_order_statuses.last.job_status).to eq(JobStatus.completed)
      end

      it "returns no link and keeps the stored legacy draft when Shopify does not answer the locked read" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        order.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/7", shopify_draft_order_fingerprint: nil)
        shopify.status = 502

        expect(order.reload.checkout_link.value).to be_nil
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/7")
        expect(shopify.calls.map { |c| c[:query][/\b(draftOrder\w+|getDraftOrder)\b/] }).to eq(%w[getDraftOrder])
      end

      it "drops a stored id Shopify no longer knows and creates a new draft, deleting nothing" do
        quoted_task!("Task #1", price: 20, service_price: 0, service_quantity: 0)
        order.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/7", shopify_draft_order_fingerprint: nil)
        shopify.missing_ids = ["gid://shopify/DraftOrder/7"]

        expect(order.reload.checkout_link.value).to eq("https://pay.example/inv-1")
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(shopify.deleted_ids).to be_empty
        expect(shopify.calls.map { |c| c[:query][/\b(draftOrder\w+|getDraftOrder)\b/] })
          .to eq(%w[getDraftOrder draftOrderCreate getDraftOrder])
      end

      it "treats an empty (but non-null) draftOrder as found, not gone: no re-create" do
        fingerprint = described_class.find(order.id).quote_fingerprint
        order.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/9001", shopify_draft_order_fingerprint: fingerprint)
        allow(shopify).to receive(:query).and_return(ShopSpecHelpers::FakeShopifyAdmin::Response.new(200, { "data" => { "draftOrder" => {} } }))
        expect(order.checkout_link.value).to be_nil
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(shopify).to have_received(:query).once
      end
    end
  end

  describe "#tasks_missing_information" do
    it "lists the tasks lacking a job type or a required service, oldest first" do
      order = create(:job_order)
      typed = create(:job_type)
      group = create(:job_service_group, job_type: typed)
      service = create(:job_service, job_service_group: group)
      later = order.job_tasks.create!(title: "no type", created_at: 1.hour.ago)
      earlier = order.job_tasks.create!(title: "no service", job_type: typed, created_at: 2.hours.ago)
      order.job_tasks.create!(title: "complete", job_type: typed, job_service: service)

      expect(order.tasks_missing_information).to eq([earlier, later])
    end

    it "loads job types and service groups once, whatever the number of tasks" do
      order = create(:job_order)
      3.times { order.job_tasks.create!(title: "T", job_type: create(:job_type)) }
      queries = count_queries(ignore: %w[SCHEMA], cached: true) { order.tasks_missing_information }
      expect(queries).to eq(3)
    end

    it "uses the tasks it is given" do
      order = create(:job_order)
      task = order.job_tasks.create!(title: "T")
      expect(order.tasks_missing_information([task])).to eq([task])
      expect(order.tasks_missing_information([])).to eq([])
    end
  end
end
