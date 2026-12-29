# frozen_string_literal: true

require "rails_helper"

# The row each task adds to its order's work fingerprint, and the amounts of one quote.
RSpec.describe JobTask, "fingerprint rows", type: :model,
  mutant_expression: ["JobTask#fingerprint_files", "JobTask#fingerprint_options", "JobTask#work_fingerprint_row"] do
  let(:job_type) { create(:job_type) }
  let(:task) { create(:job_task, job_order: create(:job_order)) }

  def blob!(name)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(name), filename: name, content_type: "model/x.stl-binary")
  end

  def row(names = {}) = JobTask.find(task.id).work_fingerprint_row(names)

  it "has no row for a task with no type, service, option or file" do
    expect(row).to be_nil
  end

  it "has a row for a task with only a type, only a service or only a file" do
    service = create(:job_service)
    task.update_columns(job_type_id: job_type.id)
    expect(row).to eq([task.id, job_type.id, nil, nil, [], [], []])

    task.update_columns(job_type_id: nil, job_service_id: service.id)
    expect(row(service.id => "Nylon")).to eq([task.id, nil, service.id, "Nylon", [], [], []])

    task.update_columns(job_service_id: nil)
    file = blob!("only.stl")
    task.staff_files.attach(file)
    expect(row).to eq([task.id, nil, nil, nil, [], [], [file.id]])
  end

  it "lists files by blob id whatever order they were attached in" do
    user_files = [blob!("a.stl"), blob!("b.stl")]
    staff_files = [blob!("c.stl"), blob!("d.stl")]
    user_files.reverse_each { |file| task.user_files.attach(file) }
    staff_files.reverse_each { |file| task.staff_files.attach(file) }

    expect(row.values_at(5, 6)).to eq([user_files.map(&:id), staff_files.map(&:id)])
  end

  it "lists options by option id then file, a missing file first, whatever order they were added in" do
    low, high = create_list(:job_option, 2).sort_by(&:id)
    task.job_task_options.create!(job_option: high)
    with_file = task.job_task_options.create!(job_option: low)
    file = blob!("opt.stl")
    with_file.option_file.attach(file)
    task.job_task_options.create!(job_option: low)

    expect(row[4]).to eq([[low.id, nil], [low.id, file.id], [high.id, nil]])
  end
end

RSpec.describe JobTaskQuote, "amounts", type: :model,
  mutant_expression: ["JobTaskQuote#price_for_option", "JobTaskQuote#service_total", "JobTaskQuote#total"] do
  let(:quote) { create(:job_task).create_job_task_quote!(price: 10, service_price: 3, service_quantity: 2) }

  it "totals the base price and the parts, a missing part price or quantity counting as nothing" do
    expect([quote.service_total, quote.total]).to eq([6, 16])
    expect(JobTaskQuote.new(price: 10, service_price: nil, service_quantity: 2).total).to eq(10)
    expect(JobTaskQuote.new(price: 10, service_price: 3, service_quantity: nil).total).to eq(10)
  end

  it "gives the price quoted for that option only, and none for an option not quoted" do
    polish, sand, other = create_list(:job_option, 3)
    quote.job_task_quote_options.create!(job_option: polish, price: 1.5)
    quote.job_task_quote_options.create!(job_option: sand, price: 2.5)

    expect(quote.price_for_option(sand.id)).to eq(BigDecimal("2.5"))
    expect(quote.price_for_option(polish.id)).to eq(BigDecimal("1.5"))
    expect(quote.price_for_option(other.id)).to be_nil
  end
end
