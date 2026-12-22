# frozen_string_literal: true

require "rails_helper"

# The help form in both languages. The request types are labelled in the page language and send the same
# values in either.
RSpec.describe "Help form language", type: :request do
  let(:values) { ["General question", "Technical issue", "Feature request", "Other"] }

  def form(locale)
    get help_path(locale: locale)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def request_types(page)
    page.css("select[name='help[type_of_request]'] option").map { |option| [option.text, option["value"]] }
  end

  def label(page, field) = page.at_css("label[for='#{field}']").text.strip

  it "labels the request types, the email field and the sharing box in French" do
    page = form("fr")

    expect(request_types(page)).to eq(
      ["Question générale", "Problème technique", "Demande de fonctionnalité", "Autre"].zip(values),
    )
    expect(label(page, "help_email")).to eq("Adresse de courriel")
    expect(label(page, "share_email"))
      .to eq("Partager votre courriel avec l'équipe si nous avons besoin de vous contacter")
    expect(page.at_css("lexxy-editor, trix-editor, [placeholder^='Expli']")["placeholder"])
      .to start_with("Expliquez votre problème")
  end

  it "keeps the English labels and values in English" do
    expect(request_types(form("en"))).to eq(values.zip(values))
  end
end
