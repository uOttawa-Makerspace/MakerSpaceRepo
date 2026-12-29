# frozen_string_literal: true

require "rails_helper"

# Enum columns a form can write: a value outside the enum is a validation error with the shared
# "Selection is not valid." message (or the attribute's own sentence), never an exception, and every enum value
# and a missing one are accepted as before.
RSpec.describe "Enum values sent by forms", type: :model do
  columns = {
    key: %i[status key_type],
    key_request: %i[user_status],
    locker: %i[audience],
    locker_rental: %i[requested_as],
    job_service_group: %i[text_field],
    staff_availability_exception: %i[covers],
    opening_hour: %i[closed_all_week sunday_closed_all_day monday_closed_all_day tuesday_closed_all_day
                     wednesday_closed_all_day thursday_closed_all_day friday_closed_all_day saturday_closed_all_day],
    project_proposal: %i[season]
  }

  own_messages = {
    %i[key_request user_status] => ["The user status is not valid", "Le statut d'utilisateur n'est pas valide"],
    %i[locker_rental requested_as] => ["The request type is not one you can choose",
                                       "Ce type de demande n'est pas disponible pour vous"]
  }
  shared = ["Selection is not valid.", "Sélection non valide."]

  columns.each do |factory, attributes|
    attributes.each do |attribute|
      describe "#{factory}.#{attribute}" do
        let(:record) { build(factory) }
        english, french = own_messages.fetch([factory, attribute], shared)

        it "accepts every enum value, and a missing one as before" do
          values = record.class.defined_enums.fetch(attribute.to_s).keys + [nil]
          values.each do |value|
            record.public_send(:"#{attribute}=", value)
            record.valid?
            # A missing value may still be refused as required where the model asks for presence.
            expect(record.errors.details[attribute]).not_to include(a_hash_including(error: :inclusion)),
                                                            "expected #{value.inspect} to be accepted"
          end
        end

        it "refuses another value with a message in English and French instead of raising" do
          expect { record.public_send(:"#{attribute}=", "bogus") }.not_to raise_error
          expect(record).not_to be_valid
          expect(record.errors[attribute]).to eq([english])
          I18n.with_locale(:fr) do
            record.valid?
            expect(record.errors[attribute]).to eq([french])
          end
        end
      end
    end
  end
end
