# frozen_string_literal: true

require "rails_helper"

# Staff read the customer's name on a job order, marked, after the account is deleted: no profile link and no email.
RSpec.describe "Job order pages of a deleted customer",
               :aggregate_failures,
               type: :request,
               mutant_expression: "JobOrdersController*" do
  let(:gone) { create(:user, :regular_user, name: "Gus Gone", username: "gusgone", email: "gus.gone@uottawa.ca") }
  let(:live) { create(:user, :regular_user, name: "Lena Live", username: "lenalive", email: "lena.live@uottawa.ca") }
  let(:staff) { create(:user, :staff) }
  let!(:order) { order_of(gone).tap { |made| add_quoted_tasks!(made) } }

  before do
    seed_job_order_message!
    seed_job_types!
  end

  def order_of(owner)
    make_job_order!(owner: owner, status_key: :completed, staff: staff)
  end

  def page = Nokogiri::HTML(response.body)

  def row(listed) = page.at_css("#job-order-row-#{listed.id}")

  def customer_cell(listed) = row(listed).css("td")[2]

  def client_card = page.css(".card").find { |card| card.at_css(".card-header")&.text&.include?("Client") }

  def show_staff(path, locale: "en")
    session_login!(staff)
    get path, params: { locale: locale }
    expect(response).to have_http_status(:ok)
  end

  context "when the account is deleted" do
    before { gone.update_columns(deleted: true) }

    it "names the customer in the staff list, without a link or an email" do
      show_staff admin_job_orders_path

      expect(customer_cell(order).text.squish).to eq("Gus Gone (deleted account)")
      expect(customer_cell(order).css("a")).to be_empty
    end

    it "names the customer on the order page, without a link or an email" do
      show_staff job_order_path(order)

      expect(client_card.text.squish).to include("Name: Gus Gone (deleted account)")
      expect(client_card.text).not_to include("Email:", "gus.gone@uottawa.ca")
      expect(client_card.css("a")).to be_empty
    end

    it "names the customer on the invoice" do
      show_staff job_order_invoice_path(order)

      expect(page.text.squish).to include("Client : Gus Gone (deleted account)")
      expect(response.body).not_to include("gus.gone@uottawa.ca")
    end

    it "writes the mark in the reader's language" do
      show_staff job_order_invoice_path(order), locale: "fr"

      expect(page.text.squish).to include("Gus Gone (compte supprimé)")
    end
  end

  it "keeps the link and the email of a live customer" do
    mine = order_of(live)
    show_staff admin_job_orders_path

    expect(customer_cell(mine).at_css("a")["href"]).to eq(user_path("lenalive"))
    expect(customer_cell(mine).text.squish).to eq("Lena Live lena.live@uottawa.ca")

    get job_order_path(mine)
    expect(client_card.at_css("a")["href"]).to eq(user_path("lenalive"))
    expect(client_card.text.squish).to include("Email: lena.live@uottawa.ca")
  end

  describe "an order that names no account at all" do
    before { order.update_columns(user_id: nil) }

    it "says the user was deleted in the list, on the page and on the invoice" do
      show_staff admin_job_orders_path
      expect(customer_cell(order).text.squish).to eq("Deleted user")

      get job_order_path(order)
      expect(client_card.text.squish).to include("Deleted user")

      get job_order_invoice_path(order)
      expect(page.text.squish).to include("Client : Deleted user")
    end
  end

  describe "the staff list" do
    def add_deleted_customers(count)
      count.times do
        customer = create(:user, :regular_user)
        order_of(customer)
        customer.update_columns(deleted: true)
      end
    end

    it "reads the customers in a number of queries that does not grow with the orders" do
      session_login!(staff)
      problems = ListPageQueries.problems(
        load_page: -> { get(admin_job_orders_path) },
        add_rows: method(:add_deleted_customers),
        rows_shown: -> { page.css("tr[id^='job-order-row-']").size }
      )

      expect(problems).to be_empty, problems.join("\n")
    end
  end

  describe "what the staff list offers", mutant_expression: "JobOrdersController#admin" do
    let(:admin) { create(:user, :admin, name: "Mia Admin") }

    def values_of(name) = page.css("input[name='#{name}']").map { |box| box["value"] }

    before do
      # Rows stored in another order than the page shows them.
      JobType.create!(id: 1_000_002, name: "Later type", description: "Stored first")
      JobType.create!(id: 1_000_001, name: "Earlier type", description: "Stored second")
      create(:user, :staff, name: "Zed Staff")
      create(:user, :staff, name: "Abe Staff")
      create(:user, :regular_user, name: "Cal Customer")
      session_login!(admin)
      get admin_job_orders_path
    end

    it "offers the staff by name, every status but Draft and the job types in id order" do
      offered = page.css("#jo-staff-select-list option").map(&:text).reject { |name| name.start_with?("Select") }

      expect(offered).to eq(User.staff.pluck(:name).sort_by(&:downcase))
      expect(offered).to include("Abe Staff", "Zed Staff")
      expect(offered).not_to include("Cal Customer")
      expect(values_of("job_status_filter[]")).to match_array(JobStatus.pluck(:name) - ["Draft"])
      expect(values_of("job_type_filter[]").last(2)).to eq(["Earlier type", "Later type"])
    end
  end
end
