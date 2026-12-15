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

  it "makes no preview, and saves nothing, when a regular user submits the form" do
    DesignDay.instance
    sign_in_as(:regular)
    perform_enqueued_jobs { patch "/admin/design_day", params: params }
    expect(response).to redirect_to(root_path)
    expect(DesignDay.current.floorplans).to be_empty
    expect(ActiveStorage::VariantRecord.count).to eq(0)
  end
end
