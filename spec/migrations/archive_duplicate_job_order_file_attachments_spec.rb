# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117150000_archive_duplicate_job_order_file_attachments")

# PostgreSQL schema changes are transactional, so every example (the archive schema, the record table and the
# moved rows) is rolled back, and the test database keeps the schema it had before. The test database is built
# from db/schema.rb, which has no archive schema, so each example creates it as the earlier archive migration did.
RSpec.describe ArchiveDuplicateJobOrderFileAttachments do
  let(:connection) { ActiveRecord::Base.connection }
  let(:user) { create(:user, :regular_user) }
  let(:order) { JobOrder.create!(user: user) }
  let(:task) { JobTask.create!(job_order: order, title: "Main Task") }

  before { connection.execute("CREATE SCHEMA IF NOT EXISTS archive") }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  def blob(name = "part.stl") = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("solid"), filename: name)

  def attach(record, name, file) = ActiveStorage::Attachment.create!(record: record, name: name, blob: file).id

  let(:row_columns) { "id, blob_id, created_at, name, record_id, record_type" }

  def attachment_rows = connection.select_rows("SELECT #{row_columns} FROM active_storage_attachments ORDER BY id")

  def archived_ids = connection.select_values("SELECT id FROM archive.job_order_file_attachments ORDER BY id")

  def archive_exists?
    connection.select_value("SELECT to_regclass('archive.job_order_file_attachments')::text").present?
  end

  # A legacy order as the 2025 move to tasks left it: each order-level file is also on a task, under the same name.
  def legacy_files!
    client = blob("client.stl")
    staff = blob("staff.pdf")
    task_ids = [attach(task, "user_files", client), attach(task, "staff_files", staff)]
    order_ids = [attach(order, "user_files", client), attach(order, "staff_files", staff)]
    [order_ids, task_ids]
  end

  describe "#up" do
    it "copies the order-level rows to the archive, ids kept, removes them and leaves the task rows and blobs" do
      order_ids, task_ids = legacy_files!
      other_task_row = attach(JobTask.create!(job_order: order, title: "Second"), "user_files", blob("other.stl"))
      before = attachment_rows

      migrate(:up)

      expect(archived_ids).to eq(order_ids)
      archived = connection.select_rows("SELECT #{row_columns} FROM archive.job_order_file_attachments ORDER BY id")
      expect(archived).to eq(before.select { |row| order_ids.include?(row.first) })
      expect(attachment_rows.map(&:first)).to contain_exactly(*task_ids, other_task_row)
      expect(ActiveStorage::Blob.count).to eq(3)
      expect(order.reload.user_files).not_to be_attached
      expect(task.reload.user_files.map(&:filename).map(&:to_s)).to eq(["client.stl"])
    end

    it "stops with the counts, changing nothing, when an order-level file is on no task of the order" do
      legacy_files!
      attach(order, "user_files", blob("only-here.stl"))
      before = attachment_rows

      expect { migrate(:up) }.to raise_error(/1 of 3 order-level file attachment rows have no copy on a task/)
      expect(attachment_rows).to eq(before)
      expect(archive_exists?).to be(false)
    end

    it "does not count a file on a task under the other name, or on another order's task, as a copy" do
      shared = blob
      attach(task, "staff_files", shared)
      attach(JobTask.create!(job_order: JobOrder.create!(user: user), title: "Elsewhere"), "user_files", shared)
      attach(order, "user_files", shared)

      expect { migrate(:up) }.to raise_error(/1 of 1 order-level file attachment rows have no copy/)
    end
  end

  describe "#down" do
    it "puts every archived row back with its own id and drops the record table" do
      legacy_files!
      before = attachment_rows
      migrate(:up)

      migrate(:down)

      expect(attachment_rows).to eq(before)
      expect(archive_exists?).to be(false)
      expect(order.reload.user_files.map(&:filename).map(&:to_s)).to eq(["client.stl"])
    end

    it "stops with the count, restoring nothing, when an archived row's order no longer exists" do
      legacy_files!
      migrate(:up)
      after_up = attachment_rows
      JobTask.where(job_order_id: order.id).delete_all
      connection.execute("DELETE FROM active_storage_attachments WHERE record_type = 'JobTask'")
      connection.execute("DELETE FROM job_orders WHERE id = #{order.id}")

      expect { migrate(:down) }.to raise_error(/whose job order no longer exists: 2/)
      expect(archived_ids.size).to eq(2)
      expect(attachment_rows).to eq(after_up.reject { |row| row.last == "JobTask" })
    end

    it "stops with the count, restoring nothing, when an archived row's blob no longer exists" do
      legacy_files!
      migrate(:up)
      blob_id = connection.select_value(
        "SELECT blob_id FROM archive.job_order_file_attachments WHERE name = 'user_files'"
      )
      connection.execute("DELETE FROM active_storage_attachments WHERE blob_id = #{blob_id}")
      connection.execute("DELETE FROM active_storage_blobs WHERE id = #{blob_id}")

      expect { migrate(:down) }.to raise_error(/whose blob no longer exists: 1/)
      expect(archived_ids.size).to eq(2)
    end
  end
end

# The order page and the invoice of a legacy order, before and after the archive: the order page lists every file
# from its task, and the invoice does not change.
RSpec.describe ArchiveDuplicateJobOrderFileAttachments, "on a legacy order's pages", type: :request do
  let(:owner) { create(:user, :regular_user) }
  let(:order) { make_job_order!(owner: owner, status_key: :staff_approval) }
  let(:task) { order.job_tasks.create!(title: "Task #1", job_type: JobType.find_by!(name: "3D Print")) }

  before do
    ActiveRecord::Base.connection.execute("CREATE SCHEMA IF NOT EXISTS archive")
    seed_job_statuses!
    seed_job_order_message!
    seed_job_types!
    task.user_files.attach(FilesTestHelper.stl)
    task.staff_files.attach(io: StringIO.new("notes"), filename: "staff-notes.txt", content_type: "text/plain")
    ActiveStorage::Attachment.create!(record: order, name: "user_files", blob: task.user_files.first.blob)
    ActiveStorage::Attachment.create!(record: order, name: "staff_files", blob: task.staff_files.first.blob)
    session_login!(owner)
  end

  def filenames(body) = body.scan(%r{<span class="text-truncate d-block overflow-hidden">([^<]*)</span>}).flatten

  it "lists the same files, each once from its task, and renders the same invoice" do
    task_links = task.reload.user_files.map { |file| job_order_file_path(order, file) } +
                 task.staff_files.map { |file| job_order_file_path(order, file) }
    get job_order_path(order)
    page_before = response.body
    get job_order_invoice_path(order)
    invoice_before = response.body

    ActiveRecord::Migration.suppress_messages { described_class.new.up }

    get job_order_path(order)
    expect(response).to have_http_status(:ok)
    expect(page_before).to include("Order Files")
    expect(response.body).not_to include("Order Files")
    expect(filenames(page_before).uniq).to match_array(filenames(response.body))
    expect(filenames(response.body).tally.values.uniq).to eq([1])
    task_links.each { |link| expect(response.body).to include(%(href="#{link}")) }
    get job_order_invoice_path(order)
    expect(response.body).to eq(invoice_before)
  end
end
