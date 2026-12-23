require "rails_helper"

RSpec.describe ContactInfo, type: :model do
  describe "Association" do
    context "has_one" do
      it { should have_many(:opening_hours) }
    end
  end

  describe "#choose_space" do
    let(:space) { create(:space, name: "Alpha Lab") }

    def chosen(contact, choice)
      contact.choose_space(choice)
      contact.values_at(:name, :space_id)
    end

    it "names a new contact by its space, or by the typed label" do
      expect(chosen(ContactInfo.new, space.id.to_s)).to eq(["Alpha Lab", space.id])
      expect(chosen(ContactInfo.new, "#{space.id}D print desk")).to eq(["#{space.id}D print desk", nil])
      expect(chosen(ContactInfo.new, "")).to eq(["", nil])
    end

    it "takes a number with a leading zero as a label" do
      expect(chosen(ContactInfo.new, "00#{space.id}")).to eq(["00#{space.id}", nil])
    end

    it "refuses a number that is no space's, without renaming a stored contact" do
      contact = create(:contact_info, name: "Front Counter")

      expect(chosen(contact, "999999999")).to eq(["Front Counter", 999_999_999])
      expect(contact).not_to be_valid
      expect(contact.errors.full_messages).to eq(["The chosen space no longer exists. Choose another one."])
    end

    it "leaves a stored contact's name alone for a space or a blank choice" do
      contact = create(:contact_info, name: "Front Counter")

      expect(chosen(contact, space.id.to_s)).to eq(["Front Counter", space.id])
      expect(chosen(contact, "")).to eq(["Front Counter", nil])
      expect(chosen(contact, nil)).to eq(["Front Counter", nil])
    end

    it "renames a stored contact to a typed label" do
      contact = create(:contact_info, name: "Front Counter", space_id: space.id)

      expect(chosen(contact, "Pop-up desk")).to eq(["Pop-up desk", nil])
    end

    it "keeps a name that was typed beside the label" do
      contact = create(:contact_info, name: "Front Counter")
      contact.name = "Main Counter"

      expect(chosen(contact, "Pop-up desk")).to eq(["Main Counter", nil])
    end
  end
end
