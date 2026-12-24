# frozen_string_literal: true

require "rails_helper"

RSpec.describe DisplayUser do
  describe ".marked" do
    it "leaves the label of a live account as it is" do
      expect(described_class.marked("Stan Stays", deleted: false)).to eq("Stan Stays")
    end

    it "marks the label of a deleted account in the reader's language" do
      marked = I18n.with_locale(:fr) { described_class.marked("Lee Left", deleted: true) }

      expect(marked).to eq("Lee Left (compte supprimé)")
    end

    it "marks it in the language asked for" do
      marked = I18n.with_locale(:fr) { described_class.marked("Lee Left", deleted: true, locale: :en) }

      expect(marked).to eq("Lee Left (deleted account)")
    end
  end

  describe ".staff_email" do
    it "gives the email of a live account" do
      expect(described_class.staff_email(User.new(email: "stan@uottawa.ca"))).to eq("stan@uottawa.ca")
    end

    it "gives none for a deleted account or for nobody" do
      expect(described_class.staff_email(User.new(email: "lee@uottawa.ca", deleted: true))).to be_nil
      expect(described_class.staff_email(nil)).to be_nil
    end
  end
end
