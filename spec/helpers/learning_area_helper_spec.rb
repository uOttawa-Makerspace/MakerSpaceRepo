# frozen_string_literal: true

require "rails_helper"

RSpec.describe LearningAreaHelper, type: :helper do
  let(:user) { create(:user, :regular_user) }
  let(:training) { create(:training) }

  before do
    helper.extend(ApplicationHelper)
    helper.instance_variable_set(:@user, user)
  end

  def open_module(level, done: false)
    create(:learning_module, training: training, level: level).tap do |learning_module|
      create(:learning_module_track, :completed, user: user, learning_module: learning_module) if done
    end
  end

  describe "#get_next_lm" do
    it "is the modules of the training the signed-in user has not completed" do
      open = open_module("Beginner")
      open_module("Advanced", done: true)

      expect(helper.get_next_lm(training)).to eq([open])
    end
  end

  describe "#get_lower_level_lm" do
    def badge = Capybara.string(helper.get_lower_level_lm(Training.find(training.id)))

    {
      %w[Advanced Beginner Intermediate] => ["Beg", "text-success"],
      %w[Advanced Intermediate] => ["Int", "text-warning-emphasis"],
      %w[Advanced] => ["Adv", "text-danger"]
    }.each do |levels, (text, css_class)|
      it "shows #{text} when #{levels.join(', ')} modules are still to do" do
        levels.each { |level| open_module(level) }

        expect(badge).to have_css("span.#{css_class}", exact_text: text)
      end
    end

    it "shows Master once every module is completed, and skips completed levels" do
      open_module("Beginner", done: true)
      expect(badge).to have_css("span.text-info-emphasis", exact_text: "Master")

      open_module("Advanced")
      expect(badge).to have_css("span.text-danger", exact_text: "Adv")
    end

    it "is written in the language of the page" do
      open_module("Beginner")

      I18n.with_locale(:fr) { expect(badge).to have_css("span", exact_text: "Déb") }
    end
  end

  describe "#return_text_color" do
    it "names the colour of each level and none for anything else" do
      colours = %w[general beginner advanced master].map { |level| helper.return_text_color(level) }

      expect(colours).to eq(["text-body", "text-success", "text-danger", nil])
    end
  end

  describe "#completed_modules_count" do
    let(:modules) do
      [["beginner", 1], ["beginner", 2], ["advanced", 3], ["advanced", 4]].map do |level, id|
        LearningModule.new(id: id, level: level)
      end
    end

    before { assign(:completed_module_ids, [1, 3, 4]) }

    it "counts the completed modules, of one level when one is given" do
      expect(helper.completed_modules_count(modules)).to eq(3)
      expect(helper.completed_modules_count(modules, "advanced")).to eq(2)
      expect(helper.completed_modules_count(modules, "beginner")).to eq(1)
      expect(helper.completed_modules_count(modules, "intermediate")).to eq(0)
    end
  end

  describe "#learning_area_shortcut_prefix" do
    it "is the address a shortcut name is added to" do
      expect("#{helper.learning_area_shortcut_prefix}lathe").to eq(helper.shortcut_learning_area_path("lathe"))
    end
  end

  describe "#levels_ordered" do
    it "lists each level present once, from general up to advanced" do
      modules = %w[advanced beginner general advanced intermediate].map { |level| LearningModule.new(level: level) }

      expect(helper.levels_ordered(modules)).to eq(%w[general beginner intermediate advanced])
      expect(helper.levels_ordered(modules.first(2))).to eq(%w[beginner advanced])
    end
  end
end
