# frozen_string_literal: true

require "rails_helper"

RSpec.describe LearningModuleTrackHelper, type: :helper do
  describe "#status_button" do
    def button(status) = Capybara.string(helper.status_button(LearningModuleTrack.new(status: status)))

    it "shows nothing without a track" do
      expect(helper.status_button(nil)).to be_nil
    end

    {
      "completed" => ["Completed", "text-success.border-success"],
      "in_progress" => ["In progress", "text-secondary.border-secondary"],
      nil => ["Not started", "text-secondary.border-secondary"]
    }.each do |status, (text, classes)|
      it "shows #{text} for a #{status || 'blank'} track" do
        expect(button(status)).to have_css(
          "span.btn.btn-sm.mt-auto.w-100.#{classes}[role='status'][aria-label='Status: #{text}']", exact_text: text
        )
      end
    end

    it "is written in the language of the page" do
      I18n.with_locale(:fr) do
        label = I18n.t("learning_module_track.status.completed")
        expect(button("completed")).to have_css("span", exact_text: label)
        expect(label).not_to eq("Completed")
      end
    end
  end
end
