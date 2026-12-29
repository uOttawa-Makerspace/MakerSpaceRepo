# frozen_string_literal: true

require "rails_helper"

# What a job order bills, and which statuses allow quoting, declining, paying and settling a Shopify draft. The status
# rules are pinned as full tables over every status (and no status), so adding or dropping one changes a result here.
RSpec.describe JobOrder, "money rules", type: :model,
  mutant_expression: ["JobOrder.draft_settlement",
    "JobOrder.quoted_status?",
    "JobOrder.priced_quote_status?",
    "JobOrder.quotable_statuses",
    "JobOrder.declinable_statuses",
    "JobOrder.money_taken_status?",
    "JobOrder.editable_status?",
    "JobOrder.money_string",
    "JobOrder#quote_fingerprint",
    "JobOrder#quote_snapshot",
    "JobOrder#quoted_option_prices",
    "JobOrder#total_price",
    "JobOrder#parts_charged?",
    "JobOrder#quote_lines",
    "JobOrder#task_quote_lines"] do
  include JobOrderSpecHelpers

  before { seed_job_statuses! }

  let(:keys) { JobStatus::STATUS_NAMES.keys }

  def status(key) = key && JobStatus.public_send(key)

  # The keys of every status (and nil) for which the block answers true; anything else must answer false.
  def accepted
    ([nil] + keys).select do |key|
      answer = yield status(key)
      expect(answer).to be(true).or(be(false))
      answer
    end
  end

  it "counts money as taken only for Paid and Picked-Up" do
    expect(accepted { |s| described_class.money_taken_status?(s) }).to eq(%i[paid picked_up])
  end

  it "counts a quote in the customer's hands from the quote until the completed order" do
    expect(accepted { |s| described_class.quoted_status?(s) })
      .to eq(%i[user_approval sent_reminder waiting_processed being_processed completed])
  end

  it "needs a priced quote to send, remind, approve or complete, but not to process" do
    expect(accepted { |s| described_class.priced_quote_status?(s) })
      .to eq(%i[user_approval sent_reminder waiting_processed completed])
  end

  it "lets the owner edit only before the quote" do
    expect(accepted { |s| described_class.editable_status?(s) }).to eq(%i[draft staff_approval])
  end

  it "quotes from every status that has not been paid" do
    expect(described_class.quotable_statuses.map(&:name))
      .to match_array((keys - %i[paid picked_up]).map { |key| status(key).name })
  end

  it "declines from every quotable status except an already declined order" do
    expect(described_class.declinable_statuses.map(&:name))
      .to match_array((keys - %i[paid picked_up declined]).map { |key| status(key).name })
  end

  describe "the draft settlement of a move between statuses" do
    def settlement(from, destination)
      to = destination == :deleted ? described_class::DELETED : status(destination)
      described_class.draft_settlement(status(from), to)
    end

    it "keeps the draft for an order entering Completed, from any status" do
      ([nil] + keys).each { |from| expect(settlement(from, :completed)).to eq(:none), from.inspect }
    end

    it "leaves the draft alone when an order leaves Paid for another status" do
      (keys - %i[completed]).each { |to| expect(settlement(:paid, to)).to eq(:none), to.inspect }
    end

    it "settles as paid when money is being taken" do
      (keys - %i[paid] + [nil]).each do |from|
        expect(settlement(from, :paid)).to eq(:paid), from.inspect
        expect(settlement(from, :picked_up)).to eq(:paid), from.inspect
      end
    end

    it "settles a delete by what was already paid: the record of a Paid or Picked-Up order survives" do
      expect(settlement(:paid, :deleted)).to eq(:paid)
      expect(settlement(:picked_up, :deleted)).to eq(:paid)
      (keys - %i[paid picked_up] + [nil]).each do |from|
        expect(settlement(from, :deleted)).to eq(:unpaid), from.inspect
      end
    end

    it "settles every other move as unpaid, also from no status, Completed and Picked-Up" do
      others = keys - %i[completed paid picked_up]
      ([nil, :completed, :picked_up] + others).each do |from|
        others.each { |to| expect(settlement(from, to)).to eq(:unpaid), "#{from.inspect} -> #{to}" }
      end
    end
  end

  describe "what is billed" do
    let(:order) { create(:job_order, user: create(:user, :regular_user)) }
    let(:polish) { JobOption.create!(name: "Polish", fee: 1) }

    def quoted_task!(title, price:, service_price: 0, service_quantity: 0, job_order: order)
      job_order.job_tasks.create!(title: title).tap do |task|
        task.create_job_task_quote!(price: price, service_price: service_price, service_quantity: service_quantity)
      end
    end

    def fresh = described_class.find(order.id)

    def digest(components) = Digest::SHA256.hexdigest(components.sort.to_json)

    it "writes amounts with two decimals, rounding half a cent up, and no amount as zero" do
      expect(described_class.money_string(nil)).to eq("0.00")
      expect(described_class.money_string(3)).to eq("3.00")
      expect(described_class.money_string(12.345)).to eq("12.35")
      expect(described_class.money_string(BigDecimal("12.344"))).to eq("12.34")
    end

    it "fingerprints each money component of each task and line item" do
      first = quoted_task!("First", price: 20, service_price: 3, service_quantity: 2)
      first.job_task_quote.job_task_quote_options.create!(job_option: polish, price: 4)
      second = quoted_task!("Second", price: 5.5)
      order.job_tasks.create!(title: "Unquoted")
      rush = order.job_quote_line_items.create!(description: "Rush", price: 2.5)

      expect(fresh.quote_fingerprint).to eq(digest([
        [first.id, "service", "20.00"], [first.id, "parts", "6.00"], [first.id, "option:#{polish.id}", "4.00"],
        [second.id, "service", "5.50"], [0, "line_item:#{rush.id}", "2.50"]
      ]))
    end

    it "charges parts only when both the part price and the quantity are above zero" do
      no_price = quoted_task!("No price", price: 1, service_price: 0, service_quantity: 3)
      no_quantity = quoted_task!("No quantity", price: 2, service_price: 3, service_quantity: 0)
      blank = quoted_task!("Blank", price: 3, service_price: nil, service_quantity: nil)
      small = quoted_task!("Small", price: 4, service_price: 0.5, service_quantity: 0.5)
      uncounted = quoted_task!("Uncounted", price: 6, service_price: 3, service_quantity: nil)

      expect(fresh.quote_fingerprint).to eq(digest([
        [no_price.id, "service", "1.00"], [no_quantity.id, "service", "2.00"], [blank.id, "service", "3.00"],
        [small.id, "service", "4.00"], [small.id, "parts", "0.25"], [uncounted.id, "service", "6.00"]
      ]))
      titles = fresh.shopify_draft_order_line_items.map { |line| line[:title] }
      expect(titles.grep(/Parts/)).to eq(["Small Parts Fee"])
    end

    it "lists tasks and their options in id order whatever order the rows are stored in" do
      low = polish
      high = JobOption.create!(name: "Sand", fee: 1)
      first = quoted_task!("First", price: 1)
      quoted_task!("Second", price: 2)
      first.job_task_quote.job_task_quote_options.create!(job_option: high, price: 2)
      first.job_task_quote.job_task_quote_options.create!(job_option: low, price: 1)
      order.job_quote_line_items.create!(description: "Rush", price: 1)
      order.job_quote_line_items.create!(description: "Setup", price: 2)
      # an updated row is stored again after the others, so an unordered read now returns First last
      first.touch
      store_rows_newest_first("job_quote_line_items")

      snapshot = fresh.quote_snapshot
      expect(snapshot.tasks.map(&:title)).to eq(%w[First Second])
      expect(snapshot.line_items.map(&:description)).to eq(%w[Rush Setup])
      expected_options = [low, high].map { |option| "First #{option.name}" }
      expect(fresh.shopify_draft_order_line_items.map { |line| line[:title] }[1, 2]).to eq(expected_options)
    end

    it "adds up the quotes, their options and the line items, counting a missing option or line price as nothing" do
      task = quoted_task!("First", price: 10, service_price: 3, service_quantity: 2)
      task.job_task_quote.job_task_quote_options.create!(job_option: polish, price: 4)
      task.job_task_quote.job_task_quote_options
          .create!(job_option: JobOption.create!(name: "Sand", fee: 1), price: 1).update_column(:price, nil)
      order.job_quote_line_items.create!(description: "Rush", price: 5)
      order.job_quote_line_items.create!(description: "No price", price: 1).update_column(:price, nil)

      expect(fresh.total_price).to eq(25)
      expect(fresh.shopify_draft_order_line_items.last[:originalUnitPriceWithCurrency][:amount]).to eq(5)
    end

    it "gives the quoted option prices of this order's tasks only, by task and option" do
      sand = JobOption.create!(name: "Sand", fee: 1)
      task = quoted_task!("First", price: 1)
      other_task = quoted_task!("Second", price: 1)
      task.job_task_quote.job_task_quote_options.create!(job_option: polish, price: 4.5)
      other_task.job_task_quote.job_task_quote_options.create!(job_option: sand, price: 2)
      stranger = create(:job_order, user: create(:user, :regular_user))
      quoted_task!("Elsewhere", price: 1, job_order: stranger)
        .job_task_quote.job_task_quote_options.create!(job_option: polish, price: 9)

      expect(fresh.quoted_option_prices)
        .to eq([task.id, polish.id] => BigDecimal("4.5"), [other_task.id, sand.id] => 2)
    end
  end
end
