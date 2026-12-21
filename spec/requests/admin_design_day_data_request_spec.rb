# frozen_string_literal: true

require "rails_helper"

# The public data the Design Day app reads. Reading never creates the design day row; saving does.
RSpec.describe "GET /admin/design_day/data", type: :request, mutant_expression: "Admin::DesignDaysController*" do
  after { DesignDay.unscoped.find_each(&:destroy) }

  it "answers the blank default without creating a row when none exists" do
    DesignDay.unscoped.delete_all
    expect { get "/admin/design_day/data" }.not_to change(DesignDay.unscoped, :count)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      "id" => nil, "day" => Time.zone.today.to_s, "is_live" => false, "sheet_key" => "", "show_floorplans" => true,
      "show_floorplans_day2" => true,
      "semester" => DesignDay.new(day: Time.zone.today).semester.to_s, "year" => Time.zone.today.year,
      "floorplan_urls" => nil, "floorplan_titles" => nil, "design_day_schedules" => []
    )
  end

  it "answers the saved row unchanged" do
    row = DesignDay.create!(day: Date.new(2026, 3, 14), sheet_key: "KEY123", is_live: true, show_floorplans: false)
    get "/admin/design_day/data"
    expect(response.parsed_body).to eq(
      "id" => row.id, "day" => "2026-03-14", "is_live" => true, "sheet_key" => "KEY123", "show_floorplans" => false,
      "show_floorplans_day2" => true,
      "semester" => "winter", "year" => 2026, "floorplan_urls" => nil, "floorplan_titles" => nil,
      "design_day_schedules" => []
    )
  end

  context "with floorplans and schedules" do
    let!(:row) do
      DesignDay.create!(day: Date.new(2026, 3, 14), sheet_key: "KEY123", is_live: true, show_floorplans: true)
    end

    def attach_floorplan(filename, **metadata)
      row.floorplans.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")), filename: filename,
                            content_type: "image/png", metadata: metadata)
    end

    it "answers each floorplan's url and title in upload order, and the schedules" do
      attach_floorplan("level1.png", floorplan_title: "Level 1")
      attach_floorplan("atrium.png", floorplan_title: "Atrium")
      schedule = row.design_day_schedules.create!(start: "09:00", end: "10:00", ordering: 1, title_en: "Setup",
                                                  title_fr: "Installation", event_for: :judge)
      get "/admin/design_day/data"
      expect(response.parsed_body.except("floorplan_urls", "design_day_schedules")).to eq(
        "id" => row.id, "day" => "2026-03-14", "is_live" => true, "sheet_key" => "KEY123", "show_floorplans" => true,
        "show_floorplans_day2" => true, "semester" => "winter", "year" => 2026,
        "floorplan_titles" => ["Level 1", "Atrium"]
      )
      expect(response.parsed_body["floorplan_urls"])
        .to match([%r{\Ahttp://www\.example\.com/rails/active_storage/disk/.+/level1\.png\z},
                   %r{\Ahttp://www\.example\.com/rails/active_storage/disk/.+/atrium\.png\z}])
      expect(response.parsed_body["design_day_schedules"]).to contain_exactly(
        include("id" => schedule.id, "design_day_id" => row.id, "event_for" => "judge", "ordering" => 1,
                "title_en" => "Setup", "title_fr" => "Installation")
      )
    end

    it "answers the floorplans in upload order even when the database reads their rows in another order" do
      attach_floorplan("level1.png", floorplan_title: "Level 1")
      attach_floorplan("atrium.png", floorplan_title: "Atrium")
      store_rows_newest_first(:active_storage_attachments)
      get "/admin/design_day/data"
      expect(response.parsed_body["floorplan_titles"]).to eq(["Level 1", "Atrium"])
      expect(response.parsed_body["floorplan_urls"]).to match([%r{/level1\.png\z}, %r{/atrium\.png\z}])
    end

    it "reads the same number of rows whatever the number of floorplans" do
      attach_floorplan("level1.png")
      one = count_queries { get "/admin/design_day/data" }
      3.times { |i| attach_floorplan("plan#{i}.png") }
      expect(count_queries { get "/admin/design_day/data" }).to eq(one)
      expect(response.parsed_body["floorplan_urls"].size).to eq(4)
    end
  end

  it "still creates the row when an admin opens the form" do
    DesignDay.unscoped.delete_all
    sign_in_as(:admin)
    expect { get "/admin/design_day" }.to change(DesignDay.unscoped, :count).by(1)
  end
end
