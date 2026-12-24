# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerRentalsHelper, type: :helper do
  describe "#requested_as_label" do
    it "names each request type in the page language" do
      labels = %w[general staff student].map { |type| helper.requested_as_label(LockerRental.new(requested_as: type)) }
      french = I18n.with_locale(:fr) { %w[general staff student].map { |type| helper.requested_as_label(LockerRental.new(requested_as: type)) } }

      expect(labels).to eq(%w[General Staff Student])
      expect(french).to eq(%w[Général Personnel Étudiant])
    end

    it "is blank for a rental with no recorded request type" do
      expect(helper.requested_as_label(LockerRental.new(requested_as: nil))).to eq("")
    end
  end

  describe "#locker_rental_state_display" do
    it "names the state in the page language" do
      rental = LockerRental.new(state: :await_payment)

      expect(Nokogiri::HTML(helper.locker_rental_state_display(rental)).text).to eq("Await payment")
      expect(Nokogiri::HTML(I18n.with_locale(:fr) { helper.locker_rental_state_display(rental) }).text).to eq("En attente de paiement")
    end

    {
      "reviewing" => ["text-bg-secondary", "fa-solid fa-hourglass-half"],
      "await_payment" => ["text-bg-info", "fa-solid fa-credit-card"],
      "active" => ["text-bg-success", "fa-solid fa-circle-check"],
      "cancelled" => ["text-bg-danger", "fa-solid fa-circle-xmark"]
    }.each do |state, (colour, icon)|
      it "draws a #{state} rental as a #{colour} badge with its icon before the name" do
        html = helper.locker_rental_state_display(LockerRental.new(state: state))
        badge = Nokogiri::HTML5.fragment(html).at_css("span")

        expect(badge["class"]).to eq("badge #{colour}")
        expect(badge.element_children.map { |child| [child.name, child["class"]] }).to eq([["i", "#{icon} me-1"]])
        expect(badge.children.first.name).to eq("i")
        expect(badge.text).to eq(I18n.t("lockers.state_badge.#{state}"))
      end
    end
    it "is empty without a rental" do
      expect(helper.locker_rental_state_display(nil)).to eq("")
    end
  end

  describe "#locker_tenant_search_text" do
    let(:tenant) do
      build_stubbed(:user, name: "Gina Gone", username: "ginagone", email: "gina@uottawa.ca", student_id: "7654321")
    end

    it "holds the name, username, email and student number of a live account" do
      expect(helper.locker_tenant_search_text(tenant)).to eq("Gina Gone ginagone gina@uottawa.ca 7654321")
    end

    it "holds only the name and the marked username of a deleted account" do
      tenant.deleted = true

      expect(helper.locker_tenant_search_text(tenant).squish).to eq("Gina Gone ginagone (deleted account)")
    end
  end

  describe "#held_payment_instruction" do
    def instruction(reason, state)
      helper.held_payment_instruction(LockerPayment.new(hold_reason: reason), LockerRental.new(state: state))
    end

    def text(key) = I18n.t("lockers.held_payments.reasons.#{key}", raise: true)

    it "tells staff what settles the payment on a rental that is not active" do
      LockerRental::SETTLEABLE_HOLD_REASONS.each do |reason|
        expect(instruction(reason, :await_payment)).to eq(text(reason))
      end
    end

    it "gives the refund wording for a curable payment on an active rental" do
      LockerRental::SETTLEABLE_HOLD_REASONS.each do |reason|
        expect(instruction(reason, :active)).to eq(text("#{reason}_active"))
        expect(instruction(reason, :active)).not_to eq(text(reason))
      end
    end

    it "keeps the reason's own wording for a payment no assignment cures, active or not" do
      %w[rental_cancelled already_paid checkout_void].each do |reason|
        expect(instruction(reason, :active)).to eq(text(reason))
        expect(instruction(reason, :cancelled)).to eq(text(reason))
      end
    end
  end

end
