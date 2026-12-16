# frozen_string_literal: true

require "rails_helper"

# Contract: doc/api/v1/design_day.md
RSpec.describe "GET /api/v1/design_day", type: :request, mutant_expression: "Api::V1::DesignDaysController*" do
  let(:allowed) { ["https://designday.makerepo.com", "https://feature-x.design-day-react.pages.dev"] }
  let(:refused) do
    ["https://app.makerepo.com", "http://localhost:5173", "https://abc.makerepo-app.pages.dev",
     "https://uottawa-makerspace.github.io", "https://designday.makerepo.com.evil.com",
     "https://x.design-day-react.pages.dev.evil.com", "http://designday.makerepo.com", "null"]
  end

  def body = response.parsed_body

  def attach_floorplan(design_day, filename, **metadata)
    design_day.floorplans.attach(io: File.open(Rails.root.join("spec/support/assets/test.png")), filename: filename,
                                 content_type: "image/png", metadata: metadata)
  end

  after do
    DesignDay.unscoped.find_each(&:destroy)
  end

  context "with a configured design day" do
    let!(:design_day) { create(:design_day, day: Date.new(2026, 3, 14), is_live: true, sheet_key: "KEY123", show_floorplans: true) }

    it "is public and answers exactly the inventory field list" do
      get "/api/v1/design_day"
      expect(response).to have_http_status(:ok)
      expect(response.headers["Set-Cookie"]).to be_nil
      expect(body.keys).to eq(%w[year semester day sheet_key show_floorplans show_floorplans_day2 floorplan_urls
                                 floorplan_titles floorplan_days floorplan_preview_urls])
      expect(body).to include("year" => 2026, "semester" => "winter", "day" => "2026-03-14",
                              "sheet_key" => "KEY123", "show_floorplans" => true)
      expect(body["floorplan_urls"].size).to eq(1)
      expect(body["floorplan_urls"].first).to start_with("http")
      expect(body["floorplan_titles"].size).to eq(1)
      expect(body["floorplan_days"]).to eq([1])
    end

    it "sends the design day each floorplan belongs to and the day 2 switch" do
      design_day.floorplans.first.blob.update!(metadata: { floorplan_day: "2" })
      design_day.update!(show_floorplans_day2: false)
      get "/api/v1/design_day"
      expect(body["floorplan_days"]).to eq([2])
      expect(body["show_floorplans_day2"]).to be(false)
    end

    it "does not send the schedules (they now live in the Google Sheet)" do
      get "/api/v1/design_day"
      expect(body).not_to have_key("schedules")
    end

    it "carries the same values as the legacy data endpoint" do
      get "/admin/design_day/data"
      legacy = JSON.parse(response.body)
      get "/api/v1/design_day"
      expect(body.slice("year", "semester", "day", "sheet_key", "show_floorplans"))
        .to eq(legacy.slice("year", "semester", "day", "sheet_key", "show_floorplans"))
    end

    it "does not query the schedules" do
      queries = []
      sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| queries << p[:sql] if p[:sql] =~ /design_day_schedules/ }
      get "/api/v1/design_day"
      ActiveSupport::Notifications.unsubscribe(sub)
      expect(queries).to be_empty
    end

    it "answers the whole body: each floorplan's url, title and day in upload order" do
      design_day.floorplans.first.blob.update!(metadata: { floorplan_title: "Level 1", floorplan_day: "1" })
      attach_floorplan(design_day, "atrium.png", floorplan_title: "Atrium", floorplan_day: "2")
      get "/api/v1/design_day"
      expect(body.except("floorplan_urls", "floorplan_preview_urls")).to eq(
        "year" => 2026, "semester" => "winter", "day" => "2026-03-14", "sheet_key" => "KEY123",
        "show_floorplans" => true, "show_floorplans_day2" => true,
        "floorplan_titles" => ["Level 1", "Atrium"], "floorplan_days" => [1, 2]
      )
      expect(body["floorplan_urls"]).to match([%r{\Ahttp://www\.example\.com/rails/active_storage/disk/.+/floorplan\.png\z},
                                               %r{\Ahttp://www\.example\.com/rails/active_storage/disk/.+/atrium\.png\z}])
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end

    it "sends a preview of each floorplan, in the same order, that does not expire" do
      attach_floorplan(design_day, "atrium.png")
      get "/api/v1/design_day"
      previews = body["floorplan_preview_urls"]
      expect(previews).to match([%r{\Ahttp://www\.example\.com/rails/active_storage/representations/proxy/.+/floorplan\.png\z},
                                 %r{\Ahttp://www\.example\.com/rails/active_storage/representations/proxy/.+/atrium\.png\z}])
      travel 1.day do
        get "/api/v1/design_day"
        expect(body["floorplan_preview_urls"]).to eq(previews)
      end
    end

    it "serves the preview as a WebP of at most 1600 pixels, cacheable by anyone" do
      get "/api/v1/design_day"
      get body["floorplan_preview_urls"].first
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("image/webp")
      expect(response.headers["Cache-Control"]).to include("public")
      image = Vips::Image.new_from_buffer(response.body, "")
      expect([image.width, image.height].max).to be <= 1600
    end

    it "sends the file itself as the preview of a floorplan that is not resized" do
      design_day.floorplans.attach(io: StringIO.new("%PDF-1.4"), filename: "plan.pdf", content_type: "application/pdf")
      get "/api/v1/design_day"
      expect(body["floorplan_preview_urls"])
        .to match([%r{/rails/active_storage/representations/proxy/.+/floorplan\.png\z},
                   %r{/rails/active_storage/blobs/proxy/.+/plan\.pdf\z}])
    end

    it "sends the floorplans in upload order even when the database reads their rows in another order" do
      attach_floorplan(design_day, "level2.png", floorplan_title: "Level 2", floorplan_day: "1")
      attach_floorplan(design_day, "atrium.png", floorplan_title: "Atrium", floorplan_day: "2")
      store_rows_newest_first(:active_storage_attachments)
      get "/api/v1/design_day"
      expect(body["floorplan_titles"]).to eq([nil, "Level 2", "Atrium"])
      expect(body["floorplan_days"]).to eq([1, 1, 2])
      expect(body["floorplan_urls"]).to match([%r{/floorplan\.png\z}, %r{/level2\.png\z}, %r{/atrium\.png\z}])
      expect(body["floorplan_preview_urls"]).to match([%r{/floorplan\.png\z}, %r{/level2\.png\z}, %r{/atrium\.png\z}])
    end

    it "reads the same number of rows whatever the number of floorplans" do
      one = count_queries { get "/api/v1/design_day" }
      3.times { |i| attach_floorplan(design_day, "plan#{i}.png") }
      expect(count_queries { get "/api/v1/design_day" }).to eq(one)
      expect(body["floorplan_urls"].size).to eq(4)
      expect(one).to eq(3)
    end

    it "ignores a Bearer token and any cookie" do
      get "/api/v1/design_day", headers: { "Authorization" => "Bearer nonsense" }
      expect(response).to have_http_status(:ok)
    end
  end

  it "answers empty arrays, and writes nothing, when no design day exists" do
    expect { get "/api/v1/design_day" }.not_to change(DesignDay.unscoped, :count)
    expect(response).to have_http_status(:ok)
    expect(body).to include("floorplan_urls" => [], "floorplan_titles" => [], "floorplan_days" => [],
                            "floorplan_preview_urls" => [], "sheet_key" => "",
                            "show_floorplans_day2" => false)
  end

  describe "CORS" do
    it "echoes an allowed Design Day origin, without credentials" do
      allowed.each do |origin|
        get "/api/v1/design_day", headers: { "Origin" => origin }
        expect(response.headers["Access-Control-Allow-Origin"]).to eq(origin)
        expect(response.headers).not_to have_key("Access-Control-Allow-Credentials")
      end
    end

    it "answers the preflight for an allowed origin (GET only)" do
      process :options, "/api/v1/design_day", headers: {
        "Origin" => allowed.first, "Access-Control-Request-Method" => "GET"
      }
      expect(response.headers["Access-Control-Allow-Origin"]).to eq(allowed.first)
      expect(response.headers["Access-Control-Allow-Methods"]).to eq("GET, OPTIONS")
      expect(response.headers).not_to have_key("Access-Control-Allow-Credentials")
    end

    # Development/test only (Rails.env.local?): the Create React App dev server on :3000/:3001.
    it "answers the local Design Day dev server origins, without credentials" do
      %w[http://localhost:3000 http://localhost:3001].each do |origin|
        get "/api/v1/design_day", headers: { "Origin" => origin }
        expect(response.headers["Access-Control-Allow-Origin"]).to eq(origin), origin
        expect(response.headers).not_to have_key("Access-Control-Allow-Credentials"), origin
      end
      get "/api/v1/design_day", headers: { "Origin" => "http://localhost:3002" }
      expect(response.headers).not_to have_key("Access-Control-Allow-Origin")
    end

    it "sends no CORS headers to any other origin, including the staff app and localhost" do
      refused.each do |origin|
        get "/api/v1/design_day", headers: { "Origin" => origin }
        expect(response.headers).not_to have_key("Access-Control-Allow-Origin"), origin
        expect(response.headers).not_to have_key("Access-Control-Allow-Credentials"), origin
        process :options, "/api/v1/design_day", headers: {
          "Origin" => origin, "Access-Control-Request-Method" => "GET"
        }
        expect(response.headers).not_to have_key("Access-Control-Allow-Origin"), origin
      end
    end

    it "does not widen the other /api/v1 paths to the Design Day origin's detriment" do
      get "/api/v1/spaces", headers: { "Origin" => "https://app.makerepo.com" }
      expect(response.headers["Access-Control-Allow-Origin"]).to eq("https://app.makerepo.com")
    end
  end
end
