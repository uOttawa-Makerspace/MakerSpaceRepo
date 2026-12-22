# frozen_string_literal: true

require "rails_helper"

# Most lists here have three rows made as Bravo, Charlie, Alpha, and Bravo is then moved behind the others (see
# StoredRowOrder#move_to_end): a list without an order of its own reads Charlie, Alpha, Bravo. The owner and the admin
# have fixed names, as the rows scanned print them and a generated name can be one of the three.
RSpec.describe "Job order lists keep one order", type: :request, mutant_expression: "JobOrdersController*" do
  let(:owner) { create(:user, :regular_user, name: "Pat Customer") }
  let(:admin) { create(:user, :admin, name: "Zed Admin") }
  let(:names) { %w[Bravo Charlie Alpha] }

  before do
    seed_job_statuses!
    seed_job_order_message!
    seed_job_types!
  end

  def html = Nokogiri::HTML(response.body)

  # The names in the order the text shows them, each occurrence counted.
  def shown(text) = text.scan(/Bravo|Charlie|Alpha/)

  # Makes one row per name, then moves the first behind the others, the way an edit can.
  def make_and_move_first(&)
    rows = names.map(&)
    move_to_end(rows.first)
    rows
  end

  def order_with_quote(status_key)
    order = make_job_order!(owner: owner, status_key: status_key)
    task = order.job_tasks.create!(title: "Task #1")
    quote = task.create_job_task_quote!(price: 1, service_price: 0, service_quantity: 0)
    make_and_move_first do |name|
      quote.job_task_quote_options.create!(job_option: JobOption.create!(name: name, fee: 1), price: 1)
    end
    make_and_move_first { |name| order.job_quote_line_items.create!(description: name, price: 1) }
    order
  end

  it "lists the invoice's options and line items in the order they were added" do
    order = order_with_quote(:paid)
    session_login!(owner)

    get job_order_invoice_path(order)

    expect(shown(html.css("tr.item").text)).to eq(names + names)
  end

  it "lists the quote form's line items in the order they were added" do
    order = order_with_quote(:staff_approval)
    session_login!(admin)

    get job_order_path(order)

    inputs = html.css("#quote-modal input[name^='job_quote_line_items'][name$='[description]']")
    values = inputs.map { |input| input["value"] }
    expect(values.compact).to eq(names)
  end

  describe "the order lists" do
    let!(:order) { make_job_order!(owner: owner, status_key: :staff_approval) }
    let!(:draft) { make_job_order!(owner: owner, status_key: :draft) }
    let!(:draft_tasks) { make_and_move_first { |name| draft.job_tasks.create!(title: name) } }

    before do
      make_and_move_first { |name| order.job_tasks.create!(title: name, job_type: JobType.create!(name: name)) }
    end

    it "names the job types in task order on the customer's list, and links a draft to its first task" do
      session_login!(owner)

      get job_orders_path

      expect(shown(html.at_css("#job-order-row-#{order.id}").text)).to eq(names)
      link = html.at_css("a[href*='/job_orders/#{draft.id}/']")
      expect(link["href"]).to start_with(edit_job_order_job_task_path(draft, draft_tasks.first))
    end

    it "names the job types in task order on the staff list" do
      session_login!(admin)

      get admin_job_orders_path

      row = html.css("tbody tr").find { |tr| tr.at_css("a[href='#{job_order_path(order)}']") }
      expect(shown(row.text)).to eq(names)
    end
  end

  it "lists the customer's unfinished orders oldest first" do
    drafts = create_list(:job_order, 3, user: owner)
    move_to_end(drafts.first)
    drafts.each do |draft|
      draft.job_order_statuses.create!(job_status: JobStatus.draft, user: owner)
      draft.job_tasks.create!(title: "Task #1")
    end
    session_login!(owner)

    get job_orders_path

    links = html.css("a[href*='/task/']").map { |link| link["href"][%r{/job_orders/(\d+)/}, 1].to_i }
    expect(links).to eq(drafts.map(&:id))
  end

  it "preselects the first job type made for a task that has none" do
    move_to_end(JobType.find_by!(name: "3D Print"))
    order = make_job_order!(owner: owner)
    task = order.job_tasks.create!(title: "Task #1")
    session_login!(owner)

    get edit_job_order_job_task_path(order, task, step: 1)

    # no option is marked selected and there is no blank one, so the browser shows the first
    expect(html.css("#job_type_select option[selected]")).to be_empty
    expect(html.at_css("#job_type_select option").text).to eq("3D Print")
  end

  describe "the pickers" do
    let!(:job_types) { make_and_move_first { |name| JobType.create!(name: name) } }

    it "offers job types in the order they were added, in the wizard and the staff list's filter" do
      order = make_job_order!(owner: owner)
      task = order.job_tasks.create!(title: "Task #1")
      session_login!(owner)

      get edit_job_order_job_task_path(order, task, step: 1)
      expect(shown(html.css("#job_type_select option").text)).to eq(names)

      session_login!(admin)
      get admin_job_orders_path
      expect(shown(html.css("label[for^='job_type_']").text)).to eq(names)
    end

    it "offers a job type's options in the order they were added" do
      order = make_job_order!(owner: owner)
      task = order.job_tasks.create!(title: "Task #1", job_type: job_types.first)
      options = make_and_move_first { |name| JobOption.create!(name: "Option #{name}", fee: 1) }
      options.each { |option| option.job_types = [job_types.first] }
      session_login!(owner)

      get edit_job_order_job_task_path(order, task, step: 3)

      expect(shown(html.css("label[for^='job_task_option_']").text)).to eq(names)
    end
  end

  it "offers staff by name when assigning an order" do
    make_and_move_first { |name| create(:user, :staff, name: name) }
    order = make_job_order!(owner: owner, status_key: :staff_approval)
    session_login!(admin)

    get job_order_path(order)
    expect(shown(html.css("#jo-staff-select-#{order.id} option").text)).to eq(%w[Alpha Bravo Charlie])

    get admin_job_orders_path
    expect(shown(html.css("#jo-staff-select-list option").text)).to eq(%w[Alpha Bravo Charlie])
  end
end
