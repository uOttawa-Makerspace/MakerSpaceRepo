# frozen_string_literal: true

require "rails_helper"

RSpec.describe ErrorSentences do
  describe ".join" do
    it "leaves one message as it is, with or without a full stop" do
      expect([described_class.join(["A space is required"]), described_class.join(["Selection is not valid."])])
        .to eq(["A space is required", "Selection is not valid."])
    end

    it "is empty without a message" do
      expect([described_class.join([]), described_class.join(["", nil])]).to eq(["", ""])
    end

    it "puts several side by side, each ending as a sentence" do
      expect(described_class.join(["Please enter your name", "Please enter the title."]))
        .to eq("Please enter your name. Please enter the title.")
    end

    it "says the same message once, with or without its full stop" do
      expect([
        described_class.join(["Name is required", "Name is required"]),
        described_class.join(["Name is required", "Name is required."])
      ]).to eq(["Name is required", "Name is required."])
    end

    ["Done.", "Stop!", "Why?", 'He said "no."', "(See the rules.)", "[Is it open?]",
     "« Fermé. »", "“Full!”", "It’s 'late.'"].each do |ended|
      it "adds nothing after #{ended.inspect}" do
        expect(described_class.join([ended, "Next."])).to eq("#{ended} Next.")
      end
    end

    ["Room (B12)", 'Named "Lab"', "Ends in a colon:", "Version 1.2"].each do |open|
      it "adds a full stop after #{open.inspect}" do
        expect(described_class.join([open, "Next."])).to eq("#{open}. Next.")
      end
    end

    it "leaves markup as the text it was given" do
      expect(described_class.join(["<b>a</b>", "b<br>"])).to eq("<b>a</b>. b<br>.")
    end
  end

  describe ".of" do
    let(:tier) { build(:membership_tier, title_en: "", title_fr: "") }

    def read(locale)
      I18n.with_locale(locale) do
        tier.valid?
        [tier.errors.full_messages, described_class.of(tier)]
      end
    end

    %i[en fr].each do |locale|
      it "reads the record's messages in the language of the call (#{locale})", :aggregate_failures do
        messages, said = read(locale)

        expect(messages.size).to eq(2)
        expect(said).to eq(messages.map { |message| described_class.sentence(message) }.join(" "))
      end
    end

    it "takes several records and says what they share once" do
      first = User.new.tap { |user| user.errors.add(:base, "Closed") }
      second = User.new.tap { |user| user.errors.add(:base, "Closed") }
      second.errors.add(:base, "Full")

      expect(described_class.of(first, second)).to eq("Closed. Full.")
    end
  end
end
