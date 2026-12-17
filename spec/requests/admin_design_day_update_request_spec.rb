# frozen_string_literal: true

require "rails_helper"

# Saving the Design Day form makes the floorplan previews the Design Day app shows, so its first visitor does
# not wait for them.
RSpec.describe "PATCH /admin/design_day", type: :request,
  mutant_expression: ["Admin::DesignDaysController*", "DesignDay#update_with_floorplan_details"] do
  after { DesignDay.unscoped.find_each(&:destroy) }

  let(:upload) { fixture_file_upload(Rails.root.join("spec/support/assets/test.png"), "image/png") }
  let(:params) do
    { design_day: { day: "2026-03-14", sheet_key: "KEY123", floorplans: [upload], floorplan_title: ["Level 1"],
                    floorplan_day: ["1"] } }
  end

  it "makes the preview of each uploaded floorplan when an admin saves" do
    sign_in_as(:admin)
    perform_enqueued_jobs { patch "/admin/design_day", params: params }
    expect(response).to redirect_to(admin_design_day_path(day: "1"))
    floorplan = DesignDay.current.floorplans.sole
    expect(floorplan.metadata["floorplan_title"]).to eq("Level 1")
    expect(floorplan.blob.variant_records.sole.image).to be_attached
  end

  it "lists the floorplans in upload order, and saving keeps each title with its file and adds new uploads last" do
    design_day = DesignDay.instance
    %w[level1 atrium].each do |name|
      design_day.floorplans.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")),
                                   filename: "#{name}.png", content_type: "image/png")
    end
    store_rows_newest_first(:active_storage_attachments)
    sign_in_as(:admin)

    get "/admin/design_day"
    signed_ids = Nokogiri::HTML(response.body).css("input[type=hidden][name='design_day[floorplans][]']").map { it["value"] }
    expect(signed_ids.map { ActiveStorage::Blob.find_signed!(it).filename.to_s }).to eq(%w[level1.png atrium.png])

    patch "/admin/design_day", params: { design_day: {
      day: "2026-03-14", sheet_key: "KEY123", floorplans: [*signed_ids, upload],
      floorplan_title: ["Level 1", "Atrium", "Annex"], floorplan_day: %w[1 2 1]
    } }
    expect(DesignDay.current.floorplans.map { [it.filename.to_s, it.metadata["floorplan_title"]] })
      .to eq([["level1.png", "Level 1"], ["atrium.png", "Atrium"], ["test.png", "Annex"]])
  end

  describe "the details stored with each floorplan" do
    let(:design_day) { DesignDay.instance }

    before do
      %w[level1 atrium].each do |name|
        design_day.floorplans.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")),
                                     filename: "#{name}.png", content_type: "image/png")
      end
      sign_in_as(:admin)
    end

    def signed_ids = design_day.floorplans.map { it.blob.signed_id }

    def stored_details
      DesignDay.current.floorplans.map { |plan| plan.metadata.values_at("floorplan_title", "floorplan_day") }
    end

    it "keeps the title and the day of each floorplan, by position" do
      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids,
                                                         floorplan_title: %w[First Second], floorplan_day: %w[2 1] } }

      expect(stored_details).to eq([["First", "2"], ["Second", "1"]])
    end

    it "puts a floorplan whose day was left blank or not sent on day 1" do
      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids,
                                                         floorplan_title: %w[First Second], floorplan_day: ["", nil] } }
      expect(stored_details).to eq([["First", "1"], ["Second", "1"]])

      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids,
                                                         floorplan_title: %w[First Second], floorplan_day: ["2"] } }
      expect(stored_details).to eq([["First", "2"], ["Second", "1"]])
    end

    it "saves a form that sent no titles and no days, leaving the titles empty and the days on day 1" do
      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids } }

      expect(response).to redirect_to(admin_design_day_path(day: "1"))
      expect(stored_details).to eq([[nil, "1"], [nil, "1"]])
    end

    it "saves a form that sent fewer titles than floorplans" do
      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids,
                                                         floorplan_title: ["Only"], floorplan_day: %w[2 2] } }

      expect(stored_details).to eq([["Only", "2"], [nil, "2"]])
    end

    it "keeps what is already known about each file when it adds the title and the day" do
      blob = design_day.floorplans.first.blob
      blob.update!(metadata: blob.metadata.merge("note" => "kept"))

      patch "/admin/design_day", params: { design_day: { sheet_key: "K", floorplans: signed_ids,
                                                         floorplan_title: %w[First Second], floorplan_day: %w[2 1] } }

      expect(blob.reload.metadata).to include("note" => "kept", "floorplan_title" => "First", "floorplan_day" => "2")
    end
  end

  describe "the day the page shows after the save" do
    before { sign_in_as(:admin) }

    def save_and_redirect_day(**extra)
      patch "/admin/design_day", params: { design_day: { sheet_key: "K" } }.merge(extra)
      Rack::Utils.parse_query(URI(response.location).query)["day"]
    end

    it "is the day that was being edited" do
      expect(save_and_redirect_day(selected_day: "2")).to eq("2")
    end

    it "falls back to the day parameter when no selected day was sent" do
      expect(save_and_redirect_day(day: "2")).to eq("2")
    end

    it "prefers the selected day to the day parameter" do
      expect(save_and_redirect_day(selected_day: "2", day: "1")).to eq("2")
      expect(save_and_redirect_day(selected_day: "1", day: "2")).to eq("1")
    end

    it "goes to day 1 for anything that is not day 1 or day 2, or when nothing was sent" do
      expect(save_and_redirect_day(selected_day: "3")).to eq("1")
      expect(save_and_redirect_day(selected_day: "")).to eq("1")
      expect(save_and_redirect_day).to eq("1")
    end
  end

  it "tells the admin the configuration was saved, on the page after the save only" do
    sign_in_as(:admin)
    patch "/admin/design_day", params: { design_day: { day: "2026-03-14", sheet_key: "KEY123" } }
    expect(flash[:notice]).to eq(I18n.t("admin_pages.design_days.flash.updated"))
    follow_redirect!
    expect(response.body).to include(I18n.t("admin_pages.design_days.flash.updated"))
    get admin_trainings_path
    expect(response.body).not_to include(I18n.t("admin_pages.design_days.flash.updated"))
  end

  it "shows the failed-save alert on the rendered form only, not on the next page" do
    sign_in_as(:admin)
    patch "/admin/design_day", params: { design_day: { day: "" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Failed to update configuration")
    get admin_trainings_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Failed to update configuration")
  end

  it "re-renders the form, not an error page, when a refused save carried a new floorplan, and stores none" do
    sign_in_as(:admin)
    patch "/admin/design_day", params: { design_day: { day: "", floorplans: [upload] } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Failed to update configuration")
    expect(DesignDay.current.floorplans).not_to be_attached
  end

  # A blob whose stored service name is blank is refused by its own validation, which is how the metadata write of
  # the second floorplan can fail after the design day and the first floorplan were written.
  context "when one floorplan's details cannot be stored" do
    let(:design_day) { DesignDay.instance }

    before do
      %w[level1 atrium].each do |name|
        design_day.floorplans.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")),
                                     filename: "#{name}.png", content_type: "image/png")
      end
      refused = design_day.floorplans.last.blob
      refused.service_name = ""
      refused.save!(validate: false)
      sign_in_as(:admin)
    end

    it "reports the refusal once, as handled" do
      reports = []
      allow(Rails.error).to receive(:report) { |error, **options| reports << [error.class, options[:handled]] }
      signed_ids = design_day.floorplans.map { it.blob.signed_id }

      patch "/admin/design_day", params: { design_day: { sheet_key: "CHANGED", floorplans: signed_ids,
                                                         floorplan_title: %w[First Second], floorplan_day: %w[2 2] } }

      expect(reports).to eq([[ActiveRecord::RecordInvalid, true]])
    end

    it "stores nothing and queues no preview, and tells the admin" do
      signed_ids = design_day.floorplans.map { it.blob.signed_id }
      expect do
        patch "/admin/design_day", params: { design_day: {
          day: "2026-03-14", sheet_key: "CHANGED", floorplans: signed_ids,
          floorplan_title: ["First", "Second"], floorplan_day: %w[2 2]
        } }
      end.not_to have_enqueued_job(ActiveStorage::TransformJob)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Failed to update configuration")
      stored = DesignDay.current
      expect(stored.sheet_key).to eq("")
      expect(stored.floorplans.map { it.metadata["floorplan_title"] }).to eq([nil, nil])
    end
  end

  it "makes no preview, and saves nothing, when a regular user submits the form" do
    DesignDay.instance
    sign_in_as(:regular)
    perform_enqueued_jobs { patch "/admin/design_day", params: params }
    expect(response).to redirect_to(root_path)
    expect(DesignDay.current.floorplans).to be_empty
    expect(ActiveStorage::VariantRecord.count).to eq(0)
  end

  it "sends the admin home with the missing-parameter message when the form has no design_day, and saves nothing" do
    sign_in_as(:admin)
    perform_enqueued_jobs { patch "/admin/design_day", params: { selected_day: "1" } }
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to include("design_day")
    expect(DesignDay.current.sheet_key).to eq("")
    expect(ActiveStorage::VariantRecord.count).to eq(0)
  end
end
