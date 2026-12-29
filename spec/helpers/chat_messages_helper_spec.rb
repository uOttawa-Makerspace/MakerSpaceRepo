# frozen_string_literal: true

require "rails_helper"

RSpec.describe ChatMessagesHelper, type: :helper do
  let(:member) { create(:user, :regular_user, name: "Sam Member") }
  let(:staff) { create(:user, :staff, name: "Kim Staff") }
  let(:admin) { create(:user, :admin, name: "Ari Admin") }

  # The chat view has every helper; the staff form of a name comes from DisplayUserHelper.
  before { helper.extend(DisplayUserHelper) }

  def from(user) = ChatMessage.new(sender_id: user&.id)

  def deleted(account) = account.tap { |a| a.update_columns(deleted: true) }

  describe "#chat_sender_label" do
    it "calls the viewer's own message You, for members and staff" do
      expect(helper.chat_sender_label(from(member), member)).to eq("You")
      expect(helper.chat_sender_label(from(staff), staff)).to eq("You")
    end

    it "says Unknown when no account wrote the message" do
      expect(helper.chat_sender_label(from(nil), staff)).to eq("Unknown")
    end

    it "names a live sender to a member" do
      expect(helper.chat_sender_label(from(staff), member)).to eq("Kim Staff")
    end

    it "hides a deleted sender's name from a member" do
      expect(helper.chat_sender_label(from(deleted(member)), create(:user, :regular_user))).to eq("Deleted user")
    end

    it "shows staff and admins a deleted sender's name, marked" do
      message = from(deleted(member))

      expect(helper.chat_sender_label(message, staff)).to eq("Sam Member (deleted account)")
      expect(helper.chat_sender_label(message, admin)).to eq("Sam Member (deleted account)")
    end
  end

  describe "#chat_sender_staff?" do
    it "tags another live staff member or admin" do
      expect(helper.chat_sender_staff?(from(staff), member)).to be(true)
      expect(helper.chat_sender_staff?(from(admin), staff)).to be(true)
    end

    it "does not tag the viewer's own message" do
      expect(helper.chat_sender_staff?(from(staff), staff)).to be(false)
    end

    it "does not tag a member" do
      expect(helper.chat_sender_staff?(from(member), staff)).to be(false)
    end

    it "does not tag a deleted staff account" do
      expect(helper.chat_sender_staff?(from(deleted(staff)), member)).to be(false)
    end

    it "does not tag a message with no account" do
      expect(helper.chat_sender_staff?(from(nil), member)).to be(false)
    end
  end
end
