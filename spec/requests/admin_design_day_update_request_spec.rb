# frozen_string_literal: true

require "rails_helper"

# Saving the Design Day form makes the floorplan previews the Design Day app shows, so its first visitor does
# not wait for them.
RSpec.describe "PATCH /admin/design_day", type: :request, mutant_expression: "Admin::DesignDaysController*" do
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
end
