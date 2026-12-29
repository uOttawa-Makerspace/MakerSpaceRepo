# frozen_string_literal: true

require "rails_helper"

RSpec.describe DisplayUserHelper, type: :helper do
  let(:user) { create(:user, :regular_user, name: "mary jane poe", username: "maryjane") }

  def deleted(account)
    account.tap { |a| a.update_columns(deleted: true) }
  end

  def anchor(html) = Nokogiri::HTML.fragment(html).at_css("a")

  describe "#staff_user_name" do
    it "is nil for no user" do
      expect(helper.staff_user_name(nil)).to be_nil
    end

    it "is a live account's name as stored" do
      user.update_columns(name: "Mary-Jane O'Neil")

      expect(helper.staff_user_name(user)).to eq("Mary-Jane O'Neil")
    end

    it "shows the username when asked" do
      expect(helper.staff_user_name(user, attribute: :username)).to eq("maryjane")
    end

    it "marks a deleted account, around the label asked for" do
      expect(helper.staff_user_name(deleted(user))).to eq("mary jane poe (deleted account)")
      expect(helper.staff_user_name(user, attribute: :username)).to eq("maryjane (deleted account)")
    end
  end

  describe "#staff_user_link" do
    it "is nil for no user" do
      expect(helper.staff_user_link(nil)).to be_nil
    end

    it "links a live account's name to its profile, with the options given" do
      user.update_columns(name: "Mary-Jane O'Neil")
      link = anchor(helper.staff_user_link(user, class: "who", target: "_blank"))

      expect([link["href"], link.text]).to eq(["/maryjane", "Mary-Jane O'Neil"])
      expect([link["class"], link["target"]]).to eq(["who", "_blank"])
    end

    it "links the username when asked" do
      expect(anchor(helper.staff_user_link(user, attribute: :username)).text).to eq("maryjane")
    end

    it "writes markup in a name as text, linked or not" do
      user.update_columns(name: "<b>Bo</b>")

      live = helper.staff_user_link(user)
      expect(Nokogiri::HTML.fragment(live).css("b")).to be_empty
      expect(anchor(live).text).to eq("<b>Bo</b>")

      spanned = Nokogiri::HTML.fragment(helper.staff_user_link(deleted(user), class: "who"))
      expect(spanned.css("b")).to be_empty
      expect(spanned.text).to eq("<b>Bo</b> (deleted account)")
    end

    it "shows a deleted account as plain text, with no profile link" do
      expect(helper.staff_user_link(deleted(user))).to eq("mary jane poe (deleted account)")
    end

    it "keeps the class of a deleted account's name, in a span" do
      html = Nokogiri::HTML.fragment(helper.staff_user_link(deleted(user), class: "who", target: "_blank"))

      expect(html.css("a")).to be_empty
      expect(html.at_css("span.who").text).to eq("mary jane poe (deleted account)")
    end

    it "gives the link class to a link only, beside the class given" do
      expect(anchor(helper.staff_user_link(user, class: "who", link_class: "colour"))["class"]).to eq("who colour")
      expect(anchor(helper.staff_user_link(user, link_class: "colour"))["class"]).to eq("colour")

      html = Nokogiri::HTML.fragment(helper.staff_user_link(deleted(user), class: "who", link_class: "colour"))
      expect(html.at_css("span")["class"]).to eq("who")
    end

    it "writes no class on a link given none" do
      expect(anchor(helper.staff_user_link(user))["class"]).to be_nil
    end

    it "labels a deleted account as asked" do
      expect(helper.staff_user_link(deleted(user), attribute: :username)).to eq("maryjane (deleted account)")
    end
  end
end
