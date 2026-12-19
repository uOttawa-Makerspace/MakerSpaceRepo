# frozen_string_literal: true

require "rails_helper"

# Admin::MembershipsController#update changes what a membership costs and how long it lasts; only an admin may.
RSpec.describe "Admin membership tier update by role", type: :request,
                                                       mutant_expression: "Admin::MembershipsController#update" do
  include SpacesSpecHelpers

  let!(:tier) do
    create(:membership_tier, title_en: "Term", title_fr: "Session", internal_price: 25, external_price: 40,
                             duration: 120.days.to_i, hidden: false)
  end
  let(:change) do
    { membership_tier: { title_en: "Changed", internal_price: 1, external_price: 2, duration: 5, hidden: true } }
  end

  def sign_in_volunteer
    user = create(:user, :regular_user)
    create(:program, :volunteer_program, user: user)
    log_in!(user)
  end

  def tier_state = MembershipTier.order(:id).map(&:attributes)

  context "as admin" do
    before { sign_in_as(:admin) }

    it "saves the changes and redirects to the tier list with a success flash" do
      patch admin_membership_path(tier), params: change

      expect(response).to redirect_to(admin_memberships_path)
      expect(flash[:notice]).to eq(I18n.t("admin_pages.memberships.flash.updated"))
      expect(tier.reload).to have_attributes(title_en: "Changed", internal_price: 1, external_price: 2,
                                             duration: 5, hidden: true)
    end

    it "shows the success message once on the tier list it lands on" do
      patch admin_membership_path(tier), params: change
      follow_redirect!

      banners = Nokogiri::HTML(response.body).css("#flash .alert[role=alert]")
      expect(banners.map { |banner| banner.text.strip }).to eq(["Membership tier updated successfully."])
      expect(banners.first[:class]).to include("alert-success")

      get admin_memberships_path
      expect(response.body).not_to include("Membership tier updated successfully.")
    end

    it "shows the success message in French for a French request" do
      patch admin_membership_path(tier), params: change.merge(locale: "fr")
      follow_redirect!

      banners = Nokogiri::HTML(response.body).css("#flash .alert[role=alert]")
      expect(banners.map { |banner| banner.text.strip }).to eq(["Niveau d'adhésion mis à jour."])
    end

    it "keeps the tier and shows the validation message for an invalid value" do
      before_state = tier_state
      patch admin_membership_path(tier), params: { membership_tier: { internal_price: -3, duration: 0 } }

      expect(response).to redirect_to(admin_memberships_path)
      expect(flash[:alert]).to be_present
      expect(flash[:notice]).to be_nil
      expect(tier_state).to eq(before_state)
    end
  end

  %i[guest regular staff volunteer].each do |role|
    it "refuses #{role} and leaves the tier unchanged" do
      role == :volunteer ? sign_in_volunteer : sign_in_as(role)
      before_state = tier_state

      patch admin_membership_path(tier), params: change

      if role == :guest
        expect_admin_area_bounce(guest: true)
      else
        expect_admin_area_bounce(guest: false)
      end
      expect(flash[:notice]).to be_nil
      expect(tier_state).to eq(before_state)
    end
  end
end
