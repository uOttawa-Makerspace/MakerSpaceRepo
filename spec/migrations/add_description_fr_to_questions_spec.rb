# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117230000_add_description_fr_to_questions")

RSpec.describe AddDescriptionFrToQuestions do
  let(:conn) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def column = conn.columns(:questions).find { |c| c.name == "description_fr" }

  it "adds a nullable text column with no default, leaving existing questions without a French text" do
    expect(column).to have_attributes(sql_type: "text", null: true, default: nil)
    expect(create(:question).reload.description_fr).to be_nil
  end

  it "drops only the new column on down when no question has a French text, and adds it back on up" do
    question = create(:question, description: "Which tool?", description_fr: " ")

    migrate(:down)
    begin
      expect(column).to be_nil
      expect(conn.select_value("SELECT description FROM questions WHERE id = #{question.id}")).to eq("Which tool?")
    ensure
      migrate(:up)
      Question.reset_column_information
    end
    expect(column).to be_present
  end

  it "refuses to roll back while a question has a French text, changing nothing" do
    question = create(:question, description_fr: "Quel outil?")

    expect { migrate(:down) }.to raise_error(described_class::FrenchTextRecorded, /1 rows with a French text/)
    expect(question.reload.description_fr).to eq("Quel outil?")
  end
end
