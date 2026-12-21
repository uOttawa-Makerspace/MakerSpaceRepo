# frozen_string_literal: true

require "rails_helper"

# The site font arrives late unless the browser is told about it before it parses the
# stylesheet; text is then first drawn in a wider fallback and moves when Roboto swaps in.
# Every layout preloads the regular face, at the exact URL the stylesheet's @font-face
# asks for, so the browser fetches it once and early.
RSpec.describe "The font preload in the page head", type: :request do
  before { block_external_http! }

  def font_preloads
    Nokogiri::HTML(response.body).css('head link[rel="preload"][as="font"]')
  end

  def expect_one_roboto_preload
    expect(response).to have_http_status(:ok)
    expect(font_preloads.size).to eq(1)
    preload = font_preloads.first
    expect(preload["type"]).to eq("font/woff2")
    expect(preload.key?("crossorigin")).to be(true)
    expect(preload["href"]).to match(%r{\A/vite-test/assets/Roboto-VariableFont_wdth,wght-[\w-]+\.woff2\z})
    expect(compiled_css.scan(/@font-face\{[^}]*\}/).grep(/font-style:normal/).join).to include(preload["href"])
  end

  {
    "application layout (home page)" => -> { get root_path },
    "license layout" => -> { get licenses_cca_path },
    "getting_started layout" => -> { get getting_started_sua_path },
    "setting layout" => -> { sign_in_as(:regular) && get(settings_profile_path) },
    "admin_area layout" => -> { sign_in_as(:admin) && get(admin_announcements_path) },
    "staff_area layout" => -> { sign_in_as(:staff) && get(announcements_path) },
    "kiosk page" => -> { sign_in_as(:admin) && get(kiosk_path(create(:space).id)) }
  }.each do |page, visit|
    it "is in the #{page}" do
      instance_exec(&visit)

      expect_one_roboto_preload
    end
  end

  it "is not Turbo-tracked, so it never forces a full page load" do
    get root_path

    expect(font_preloads.first.key?("data-turbo-track")).to be(false)
  end
end
