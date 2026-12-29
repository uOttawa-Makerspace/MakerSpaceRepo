# frozen_string_literal: true

require "rails_helper"

# The opening-hours blocks of the contact info pages, sent as the pages render them: a block somebody
# filled in is saved or refused with a message, never left out in silence.
RSpec.describe "Admin contact info: opening-hours blocks", type: :request,
  mutant_expression: ["Admin::ContactInfosController*", "ContactInfo*", "OpeningHour*"] do
  include SpacesSpecHelpers

  let!(:info) { create(:contact_info, name: "Front Desk", phone_number: "555-0100") }
  let(:message) { "Each opening hours block needs a table header in English or French." }

  before { sign_in_as(:admin) }

  def field(name, index = 0)
    "contact_info[opening_hours_attributes][#{index}][#{name}]"
  end

  def edit_and_save(values)
    get edit_admin_contact_info_path(info)
    submit_rendered_form("form[id^=edit_contact_info]", values)
  end

  def typed_value(name)
    Nokogiri::HTML5(response.body).at_css("input[name='#{name}']")["value"]
  end

  context "with a stored block" do
    let!(:hours) { info.opening_hours.create!(target_en: "Weekdays", target_fr: "Semaine") }

    it "saves the block when one language's header is blanked, and the public page shows the other" do
      info.update!(show_hours: true)
      edit_and_save(field(:target_fr) => "", field(:monday_opening) => "09:00")

      expect(response).to redirect_to(admin_contact_infos_path)
      expect(hours.reload.target_fr).to eq("")
      expect(hours.monday_opening.strftime("%H:%M")).to eq("09:00")
      get hours_path(locale: :fr)
      expect(Nokogiri::HTML5(response.body).css("#opening-hours caption").map(&:text)).to eq(["Weekdays"])
    end

    it "refuses the edit when both headers are blanked, and keeps what was typed" do
      edit_and_save(field(:target_en) => "", field(:target_fr) => "", field(:monday_opening) => "09:00",
                    "contact_info[phone_number]" => "555-0199")

      expect(response).to have_http_status(:unprocessable_content)
      expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)).to eq([message])
      expect([typed_value(field(:monday_opening)), typed_value("contact_info[phone_number]")])
        .to eq(["09:00", "555-0199"])
      expect([hours.reload.target_en, hours.monday_opening, info.reload.phone_number])
        .to eq(["Weekdays", nil, "555-0100"])
    end

    it "refuses it in French too" do
      get edit_admin_contact_info_path(info, locale: :fr)
      submit_rendered_form("form[id^=edit_contact_info]", field(:target_en) => "", field(:target_fr) => "")

      expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text))
        .to eq(["Chaque bloc d'heures d'ouverture doit avoir un en-tête de tableau en anglais ou en français."])
    end
  end

  it "keeps saving a contact that holds an empty block without headers" do
    empty = info.opening_hours.create!

    edit_and_save("contact_info[phone_number]" => "555-0199")

    expect(response).to redirect_to(admin_contact_infos_path)
    expect(info.reload.phone_number).to eq("555-0199")
    expect(info.opening_hours).to eq([empty])
  end

  it "refuses a new block that has a closed day and no header" do
    edit_and_save(field(:sunday_closed_all_day) => "closed")

    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)).to eq([message])
    expect(info.opening_hours.reload).to be_empty
  end

  it "keeps a header typed as \"open\", the word the day choices start with" do
    edit_and_save(field(:target_en) => "open")

    expect(response).to redirect_to(admin_contact_infos_path)
    expect(info.opening_hours.reload.map(&:target_en)).to eq(["open"])
  end

  it "refuses a new block whose footer is \"open\" and has no header" do
    edit_and_save(field(:notes_en) => "open")

    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)).to eq([message])
  end

  it "lists every error of a refused edit on the page, and flashes none of them a second time" do
    edit_and_save(field(:sunday_closed_all_day) => "bogus")

    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text))
      .to contain_exactly(message, a_string_ending_with("Selection is not valid."))
    expect(flash[:alert]).to be_nil
  end

  it "saves a new block that has a header in one language only" do
    edit_and_save(field(:target_fr) => "Semaine")

    expect(response).to redirect_to(admin_contact_infos_path)
    expect(info.opening_hours.reload.map(&:target_fr)).to eq(["Semaine"])
  end

  it "refuses a footer without a header on the new page too, and keeps what was typed" do
    get new_admin_contact_info_path

    expect do
      submit_rendered_form("form[id^=new_contact_info]", field(:notes_en) => "Closed on holidays",
                                                          "contact_info[email]" => "x@example.com")
    end.to not_change(ContactInfo, :count).and not_change(OpeningHour, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML5(response.body).css("#error_explanation li").map(&:text)).to eq([message])
    expect([typed_value(field(:notes_en)), typed_value("contact_info[email]")])
      .to eq(["Closed on holidays", "x@example.com"])
  end

  it "shows the week and day states in the page's language and sends the stored words" do
    { "en" => %w[open closed hidden], "fr" => %w[ouvert fermé masqué] }.each do |locale, words|
      get edit_admin_contact_info_path(info, locale: locale)
      selects = Nokogiri::HTML5(response.body).css("#openingHours > div select")
      options = selects.map { |select| select.css("option").map { [it.text, it["value"]] } }

      expect(options.uniq).to eq([words.zip(%w[open closed hidden])])
    end
  end

  it "gives the add button one empty block to copy, however many are stored" do
    %w[Weekdays Weekends].each { |name| info.opening_hours.create!(target_en: name, notes_en: "Ring the bell") }

    get edit_admin_contact_info_path(info)

    template = Nokogiri::HTML5(response.body).at_css("template#newOpeningHourSubForm")
    headers = template.css("input[name$='[target_en]']")
    expect(headers.map { |input| [input["name"], input["value"].to_s] }).to eq([[field(:target_en, "CHILDINDEX"), ""]])
    expect(template.css("input[name$='[id]']").map { |input| input["value"].to_s }).to eq([""])
  end

  it "leaves out the empty block of the edit and new pages" do
    edit_and_save("contact_info[phone_number]" => "555-0199")
    expect(info.opening_hours.reload).to be_empty

    get new_admin_contact_info_path
    expect { submit_rendered_form("form[id^=new_contact_info]", "contact_info[email]" => "x@example.com") }
      .to change(ContactInfo, :count).by(1).and not_change(OpeningHour, :count)
  end
end
