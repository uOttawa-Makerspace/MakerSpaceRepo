# frozen_string_literal: true

require "rails_helper"

# The announcements bar shows an announcement's French text on French pages and its English text
# otherwise; a blank French text shows the English one. The bar is cached per user, so the cache
# keeps the two languages apart. The admin and staff forms save both texts; French is optional.
RSpec.describe "Announcements in English and French",
  type: :request,
  mutant_expression: [
    "StaticPagesController*",
    "AnnouncementsController*",
    "Admin::AnnouncementsController*",
  ] do
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:admin) { create(:user, :admin) }

  before do
    allow(Rails).to receive(:cache).and_return(store)
    stub_request(:get, %r{\Ahttps://simpli\.events/}).to_return(status: 500)
    stub_request(:post, %r{\Ahttps://[^/]+\.myshopify\.com/}).to_return(status: 500)
  end

  def bar_texts
    Nokogiri::HTML(response.body).css(".alert-dismissible").map { |alert| alert.text.squish }
  end

  describe "the bar", mutant_expression: "StaticPagesController#home" do
    it "shows the English text on English pages" do
      create(:announcement, public_goal: "all", description: "Workshop tonight")

      get root_path

      expect(bar_texts).to eq(["To All Visitors: Workshop tonight"])
    end

    it "shows the French text on French pages, and the English one again on English pages" do
      create(:announcement, public_goal: "all", description: "Workshop tonight", description_fr: "Atelier ce soir")

      get root_path, params: { locale: "fr" }
      expect(bar_texts).to eq(["To All Visitors: Atelier ce soir"])

      get root_path, params: { locale: "en" }
      expect(bar_texts).to eq(["To All Visitors: Workshop tonight"])
    end

    it "shows the English text on French pages when the French text is blank" do
      create(:announcement, public_goal: "all", description: "Workshop tonight", description_fr: " ")

      get root_path, params: { locale: "fr" }

      expect(bar_texts).to eq(["To All Visitors: Workshop tonight"])
    end
  end

  describe "the forms" do
    let(:fields) { { description: "Workshop tonight", public_goal: "all", active: "true", end_date: "" } }

    before { session_login!(admin) }

    it "shows the English and French fields side by side on every form" do
      announcement = create(:announcement, description: "Workshop tonight", description_fr: "Atelier ce soir")

      [new_admin_announcement_path, edit_admin_announcement_path(announcement),
       new_announcement_path, edit_announcement_path(announcement)].each do |path|
        get path
        form = Nokogiri::HTML(response.body)
        expect(form.at_css("[name='announcement[description]']")["required"]).to be_present
        expect(form.at_css("[name='announcement[description_fr]']")["required"]).to be_nil
      end
      expect(response.body).to include("Atelier ce soir")
    end

    it "labels the announcement text in French on the French staff forms" do
      announcement = create(:announcement, public_goal: "volunteer")

      [new_announcement_path, edit_announcement_path(announcement)].each do |path|
        get path, params: { locale: "fr" }
        html = Nokogiri::HTML(response.body)
        expect(html.at_css("label[for='announcement_description']").text).to eq("Annonce")
        expect(html.at_css("label[for='announcement_description_fr']").text).to eq("Annonce en français (facultatif)")
        expect(html.at_css("[name='announcement[description]']")["placeholder"]).to eq("Écrivez votre annonce ici")
      end
    end

    it "saves both texts from the admin form" do
      post admin_announcements_path, params: { announcement: fields.merge(description_fr: "Atelier ce soir") }

      expect(Announcement.last).to have_attributes(description: "Workshop tonight", description_fr: "Atelier ce soir")
    end

    it "saves an announcement with no French text from the admin form" do
      post admin_announcements_path, params: { announcement: fields }

      expect(Announcement.last).to have_attributes(description: "Workshop tonight", description_fr: nil)
    end

    it "updates the French text from the admin and staff edit forms" do
      announcement = create(:announcement, description: "Workshop tonight")

      patch admin_announcement_path(announcement), params: { announcement: { description_fr: "Atelier ce soir" } }
      expect(announcement.reload).to have_attributes(description: "Workshop tonight", description_fr: "Atelier ce soir")

      patch announcement_path(announcement), params: { announcement: { description_fr: "Atelier demain" } }
      expect(announcement.reload).to have_attributes(description: "Workshop tonight", description_fr: "Atelier demain")
    end

    it "saves both texts from the staff form" do
      post announcements_path,
        params: { announcement: fields.merge(public_goal: "volunteer", description_fr: "Atelier ce soir") }

      expect(Announcement.last).to have_attributes(description: "Workshop tonight", description_fr: "Atelier ce soir")
    end
  end
end
