# frozen_string_literal: true

require "rails_helper"

# A refusal whose sentence says which field is meant reaches the page as that sentence, without the field's name in
# front, in the language of the page. The shared defaults ("This field is required.") keep the name
# (spec/config/sentence_error_messages_spec.rb holds the rule).
RSpec.describe "Forms refused with a whole sentence", type: :request do
  def listed_problems
    Nokogiri::HTML(response.body).css("#error_explanation li").map { |item| item.text.squish }
  end

  {
    "en" => { key: ["A space is required", "A key number is required", "A keycode is required"],
              space: "A name is required for the space", certification: "A level is required." },
    "fr" => { key: ["Un espace est requis", "Un numéro de clé est requis", "Un code de clé est requis"],
              space: "Un nom est requis pour l'espace", certification: "Un niveau est requis." }
  }.each do |locale, sentences|
    describe "in #{locale}" do
      let(:space_required) { sentences[:key].first }

      it "lists the new key form's problems" do
        sign_in_as(:admin)

        post admin_keys_path, params: { key: { key_type: "regular", number: "7", space_id: "" }, locale: locale }

        expect(response).to have_http_status(:unprocessable_content)
        expect(listed_problems).to eq([space_required])
      end

      it "lists every problem of a keycard" do
        sign_in_as(:admin)

        post admin_keys_path, params: { key: { key_type: "keycard", number: "" }, locale: locale }

        expect(listed_problems).to eq(sentences[:key].drop(1))
      end

      it "says why a space was not created" do
        sign_in_as(:admin)

        expect { post admin_spaces_path, params: { space_params: { name: "" }, locale: locale } }
          .not_to change(Space, :count)

        lead = I18n.t("errors.admin.spaces.not_created", locale: locale)
        expect(flash[:alert]).to eq("#{lead} #{sentences[:space]}")
      end

      it "says why a trainee was not certified" do
        space = create(:space)
        trainer = sign_in_as(:staff, space: space)
        session = create(:training_session, user: trainer, space: space, level: "Beginner")
        trainee = create(:user)
        session.users << trainee
        # The database only holds levels the form offers, so the certification is built with another one.
        allow(Certification).to receive(:new).and_wrap_original do |original, **attributes|
          original.call(**attributes.merge(level: "Expert"))
        end

        expect { post certify_trainees_staff_training_session_path(session), params: { locale: locale } }
          .not_to change(Certification, :count)

        failure = I18n.t("errors.staff.training_sessions.certify_failure",
                         locale: locale, username: trainee.username, reason: sentences[:certification])
        expect(flash[:alert])
          .to eq(I18n.t("errors.staff.training_sessions.certify_failed", locale: locale, failures: failure))
      end
    end
  end
end
