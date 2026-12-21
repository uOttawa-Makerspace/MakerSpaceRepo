# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117230100_add_french_text_to_answers")

RSpec.describe AddFrenchTextToAnswers do
  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def rich_texts = ActionText::RichText.order(:id).pluck(:record_type, :record_id, :name, :body)

  it "changes nothing on up or on down when no answer has a French text" do
    answer = create(:answer, description: "<div>Saw</div>")
    answer.update!(description_fr: "<div><br></div>")
    before = rich_texts

    migrate(:down)
    migrate(:up)

    expect(rich_texts).to eq(before)
    expect(rich_texts.map { |row| row.take(3) }).to include(["Answer", answer.id, "description_fr"])
  end

  it "refuses to roll back while an answer has a French text, changing nothing" do
    answer = create(:answer, description: "<div>Saw</div>", description_fr: "<div>Scie</div>")
    before = rich_texts

    expect { migrate(:down) }.to raise_error(described_class::FrenchTextRecorded, /1 French texts/)
    expect(rich_texts).to eq(before)
    expect(answer.reload.description_fr.to_plain_text).to eq("Scie")
  end

  it "does not count the English texts or other records' French texts" do
    create(:answer, description: "<div>Saw</div>")
    ActionText::RichText.insert!({ record_type: "Other", record_id: 1, name: "description_fr", body: "<div>Scie</div>",
                                   created_at: Time.current, updated_at: Time.current })

    expect { migrate(:down) }.not_to raise_error
  end
end
