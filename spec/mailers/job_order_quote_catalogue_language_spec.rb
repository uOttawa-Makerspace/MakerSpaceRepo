# frozen_string_literal: true

require "rails_helper"

# The quote mail is bilingual (French, then English). Its French half names the service, its group
# and the options by their French names, or the English ones when no French name is set; its
# English half always uses the English names.
RSpec.describe JobOrderMailer, type: :mailer do
  include ActiveJob::TestHelper
  include JobOrderSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:order) { make_job_order!(owner: owner, status_key: :user_approval) }
  let(:group) { create(:job_service_group, name: "Materials") }
  let(:service) { create(:job_service, name: "PLA", unit: "g", job_service_group: group) }
  let(:option) { create(:job_option, name: "Polish") }

  before do
    seed_job_order_message!
    task = order.job_tasks.create!(title: "Print A", job_type: group.job_type, job_service: service)
    task.job_task_options.create!(job_option: option)
    task.build_job_task_quote(price: 20, service_price: 3, service_quantity: 4).save!
  end

  def quote_halves
    ActionMailer::Base.deliveries.clear
    described_class.send_job_quote(order.id).deliver_later
    perform_enqueued_jobs
    text = Nokogiri::HTML(ActionMailer::Base.deliveries.last.body.decoded).text.squish
    text.partition(I18n.t("job_order_mailer.send_job_quote.pricing", locale: :en)).values_at(0, 2)
  end

  it "uses the English names in both halves when no French name is set" do
    french, english = quote_halves

    expect(french).to include("Print A (PLA - Materials )", "• Polish")
    expect(english).to include("Print A (PLA - Materials )", "• Polish")
  end

  it "uses the French names in the French half and the English names in the English half" do
    group.update_columns(name_fr: "Matériaux") # rubocop:disable Rails/SkipsModelValidations -- sets the French name behind the loaded records, which the mail reads fresh
    service.update_columns(name_fr: "Plastique PLA") # rubocop:disable Rails/SkipsModelValidations -- sets the French name behind the loaded records, which the mail reads fresh
    option.update_columns(name_fr: "Polissage") # rubocop:disable Rails/SkipsModelValidations -- sets the French name behind the loaded records, which the mail reads fresh

    french, english = quote_halves

    expect(french).to include("Print A (Plastique PLA - Matériaux )", "• Polissage")
    expect(french).not_to include("Materials", "Polish")
    expect(english).to include("Print A (PLA - Materials )", "• Polish")
    expect(english).not_to include("Matériaux", "Polissage")
  end
end
