require "rails_helper"

RSpec.describe Answer, type: :model do
  describe "Default value" do
    context "correct field" do
      it "should be false by default" do
        answer = create(:answer)
        expect(answer.correct).to eq(false)
      end

      it "should be true" do
        answer = create(:answer, :correct)
        expect(answer.correct).to eq(true)
      end

      it "should be false for the wrong trait" do
        answer = create(:answer, :wrong)
        expect(answer.correct).to eq(false)
      end

      it "gives a wrong exam response a wrong answer" do
        response = create(:exam_response, :wrong)
        expect([response.correct, response.answer.correct]).to eq([false, false])
      end
    end
  end

  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:question).without_validating_presence }
    end

    context "has_many" do
      it { should have_many(:exam_responses) }
    end
  end

  describe "#localized_description" do
    let(:answer) { create(:answer, description: "<div>Saw</div>") }

    it "reads the French rich text on French pages and the English one on English pages" do
      answer.update!(description_fr: "<div>Scie</div>")

      expect(I18n.with_locale(:fr) { answer.reload.localized_description.to_plain_text }).to eq("Scie")
      expect(I18n.with_locale(:en) { answer.localized_description.to_plain_text }).to eq("Saw")
    end

    ["", "<div><br></div>", nil].each do |blank|
      it "reads the English text when the French one is #{blank.inspect}" do
        answer.update!(description_fr: blank) unless blank.nil?

        expect(answer.reload.localized_description(:fr).to_plain_text).to eq("Saw")
      end
    end
  end
end
