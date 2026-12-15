# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Getting started help pages", type: :request do
  def help_doc(path, locale)
    get path, params: {locale: locale}
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def steps(doc) = doc.css("section#help ol > li")

  %w[en fr].each do |locale|
    describe "in #{locale}" do
      it "links the contact note to the contact page" do
        [getting_started_sua_path, getting_started_cr_path].each do |path|
          doc = help_doc(path, locale)
          expect(doc.css("div.contact a").map { |a| a["href"] }).to eq([contact_path])
        end
      end

      it "links the licence example to the Creative Commons - Attribution page and leaves no dead links" do
        doc = help_doc(getting_started_cr_path, locale)
        expect(doc.css("section#help a").map { |a| a["href"] }).to eq([licenses_cca_path])
        expect(help_doc(getting_started_sua_path, locale).css("section#help a").map { |a| a["href"] }).to eq([new_user_path, root_path])
      end

      it "no longer mentions GitHub" do
        [getting_started_sua_path, getting_started_cr_path].each do |path|
          expect(help_doc(path, locale).text).not_to match(/github/i)
        end
      end

      it "keeps the screenshots with their alt text" do
        expect(help_doc(getting_started_sua_path, locale).css("section#help img").map { |i| i["alt"] }).to all(be_present).and(have_attributes(size: 2))
        expect(help_doc(getting_started_cr_path, locale).css("section#help img").map { |i| i["alt"] }).to all(be_present).and(have_attributes(size: 2))
      end

      it "lists the account steps as an ordered list of 4 steps, screenshots inside their step" do
        doc = help_doc(getting_started_sua_path, locale)
        expect(doc.css("section#help dl")).to be_empty
        expect(doc.css("section#help ol").size).to eq(1)
        expect(steps(doc).size).to eq(4)
        expect(steps(doc).map { |li| li.css("img").size }).to eq([1, 1, 0, 0])
      end

      it "lists the repository steps as an ordered list of 8 steps, screenshots inside their step" do
        doc = help_doc(getting_started_cr_path, locale)
        expect(doc.css("section#help dl")).to be_empty
        expect(doc.css("section#help ol").size).to eq(1)
        expect(steps(doc).size).to eq(8)
        expect(steps(doc).map { |li| li.css("img").size }).to eq([1, 1, 0, 0, 0, 0, 0, 0])
      end
    end
  end

  describe "English copy" do
    it "reads correctly on the account page" do
      text = help_doc(getting_started_sua_path, "en").text.squish
      expect(text).to include("If you don't have a MakerRepo account yet", "creating a MakerRepo account is totally free")
      expect(text).not_to include("an MakerRepo")
    end

    it "reads correctly on the repository page" do
      text = help_doc(getting_started_cr_path, "en").text.squish
      expect(text).to include("Select one of the available licenses. For example, the Creative Commons - Attribution license.")
      expect(text).to include("Optionally, add files. Submit photos")
      expect(text).not_to include("Creative Common -", "five different license")
    end
  end

  describe "French copy" do
    it "reads correctly on the repository page" do
      text = help_doc(getting_started_cr_path, "fr").text.squish
      expect(text).to include("Choisissez l'une des licences proposées. Par exemple, la licence Creative Commons - Attribution.")
      expect(text).not_to include("cinq licences")
    end
  end
end
