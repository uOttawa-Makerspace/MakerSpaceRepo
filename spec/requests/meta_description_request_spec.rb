# frozen_string_literal: true

require "rails_helper"

# Search engines show the meta description under the page title. The public layouts and
# the admin layout share one translated text, so each locale gets its own.
RSpec.describe "The meta description in the page head", type: :request do
  def descriptions
    Nokogiri::HTML(response.body).css('head meta[name="description"]').map { |m| m["content"] }
  end

  %w[en fr].each do |locale|
    context "in #{locale}" do
      let(:description) { I18n.t("common.meta_description", locale: locale) }

      it "is on the licence pages" do
        get licenses_cca_path(locale: locale)
        expect(response).to have_http_status(:ok)
        expect(descriptions).to eq([description])
      end

      it "is on the admin area" do
        sign_in_as(:admin)
        get admin_spaces_path(locale: locale)
        expect(response).to have_http_status(:ok)
        expect(descriptions).to eq([description])
      end
    end
  end

  it "has an English and a French text" do
    expect(I18n.t("common.meta_description", locale: :en)).to start_with("MakerRepo is the uOttawa Makerspace")
    expect(I18n.t("common.meta_description", locale: :fr)).to start_with("MakerRepo est la plateforme du Makerspace")
  end
end
