# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "memberships:sweep_orphan_drafts", type: :model do
  let!(:shopify) { stub_shopify_admin! }
  let(:task) { Rake::Task["memberships:sweep_orphan_drafts"] }
  let(:gid) { "gid://shopify/DraftOrder/1" }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("memberships:sweep_orphan_drafts")
    task.reenable
  end

  def run_task
    out = StringIO.new
    err = StringIO.new
    original = [$stdout, $stderr]
    $stdout = out
    $stderr = err
    status = nil
    begin
      task.invoke
    rescue SystemExit => e
      status = e.status
    end
    [out.string, err.string, status]
  ensure
    $stdout, $stderr = original
  end

  def orphan_node(membership, id: gid)
    { "id" => id, "status" => "OPEN", "createdAt" => 2.hours.ago.iso8601,
      "tags" => [Membership.draft_order_operating_tag, "membership:#{membership.id}"] }
  end

  def pending_membership
    create(:membership, status: "pending", start_date: nil, end_date: nil)
  end

  it "prints the counts and exits 0 when everything is resolved" do
    shopify.draft_pages = [[orphan_node(pending_membership)]]
    out, _err, status = run_task

    expect(out).to include("deleted: 1").and include("unresolved: 0")
    expect(shopify.deleted_ids).to eq([gid])
    expect(status).to be_nil
  end

  it "lists the unresolved and exits 1" do
    shopify.status = 502
    allow(Rails.error).to receive(:report)
    out, err, status = run_task

    expect(out).to include("unresolved: 1")
    expect(err).to include("listing open drafts")
    expect(status).to eq(1)
  end

  it "exits 2 and says so when another sweep is running" do
    allow(Membership::DraftSweep).to receive(:run).and_return(
      Membership::DraftSweep::Report.new(counts: {}, unresolved: [], unresolved_gids: [], skipped: true)
    )
    out, _err, status = run_task

    expect(out).to include("skipped: another sweep is running")
    expect(status).to eq(2)
  end

  it "documents its exit codes and the cap it reads from the sweep" do
    comment = task.full_comment

    expect(comment).to include("0 all resolved", "1 some unresolved", "2 skipped", "64 usage")
    expect(comment).to include("Membership::DraftSweep::MAX_DELETES")
  end

  it "exits 64 for an invalid CONFIRM_MAX_DELETES and sweeps nothing" do
    stub_const("ENV", ENV.to_h.merge("CONFIRM_MAX_DELETES" => "lots"))
    expect(Membership::DraftSweep).not_to receive(:run)
    _out, err, status = run_task

    expect(err).to include("CONFIRM_MAX_DELETES must be a whole number", "default cap is #{Membership::DraftSweep::MAX_DELETES}")
    expect(status).to eq(64)
  end

  it "deletes nothing over the cap and exits 1, until CONFIRM_MAX_DELETES allows it" do
    shopify.draft_pages = [Array.new(2) { |i| orphan_node(pending_membership, id: "gid://shopify/DraftOrder/#{i + 1}") }]
    stub_const("Membership::DraftSweep::MAX_DELETES", 1)
    allow(Rails.error).to receive(:report)
    _out, err, status = run_task

    expect(shopify.deleted_ids).to be_empty
    expect(err).to include("NOTHING was deleted", "CONFIRM_MAX_DELETES=2")
    expect(status).to eq(1)

    task.reenable
    stub_const("ENV", ENV.to_h.merge("CONFIRM_MAX_DELETES" => "2"))
    out, _err, status = run_task
    expect(out).to include("deleted: 2")
    expect(status).to be_nil
  end
end
