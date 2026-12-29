# frozen_string_literal: true

require "rails_helper"

# An admin previewing the site as another role: the role predicates answer for the previewed role, the
# stored role never changes, and only an admin (by the stored role) can preview, only staff or regular user.
RSpec.describe RolePreview do
  let(:admin) { create(:user, :admin) }

  describe "User#preview_as" do
    it "makes an admin answer as staff" do
      admin.preview_as("staff")

      expect(admin).to have_attributes(admin?: false, staff?: true, regular_user?: false, previewing_role?: true,
                                       previewed_role: "staff", effective_role: "staff", role: "admin")
    end

    it "makes an admin answer as a regular user" do
      admin.preview_as("regular_user")

      expect(admin).to have_attributes(admin?: false, staff?: false, regular_user?: true, role: "admin")
    end

    it "ignores a role that cannot be previewed" do
      ["admin", "volunteer", "", nil, "root"].each { |role| admin.preview_as(role) }

      expect(admin).to have_attributes(previewing_role?: false, previewed_role: nil, admin?: true)
    end

    it "ignores a preview for anyone who is not an admin by the stored role" do
      staff = create(:user, :staff).preview_as("regular_user")
      member = create(:user, :regular_user).preview_as("staff")

      expect(staff).to have_attributes(previewing_role?: false, staff?: true)
      expect(member).to have_attributes(previewing_role?: false, staff?: false)
    end

    it "never stores the previewed role, also when the user is saved and reloaded" do
      admin.preview_as("regular_user")
      admin.update!(name: "Renamed admin")
      admin.reload

      expect(admin.previewed_role).to eq("regular_user")
      expect(admin.admin?).to be(false)
      expect(User.find(admin.id)).to have_attributes(role: "admin", admin?: true, name: "Renamed admin")
    end
  end

  describe "User#previewable_role? and #can_start_previewing?" do
    it "lets an admin preview staff and regular user only, and start only when not previewing already" do
      expect(%w[staff regular_user admin volunteer].push(nil).map { |role| admin.previewable_role?(role) })
        .to eq([true, true, false, false, false])
      expect(create(:user, :staff).previewable_role?("regular_user")).to be(false)

      expect(admin.can_start_previewing?).to be(true)
      expect(admin.preview_as("staff").can_start_previewing?).to be(false)
      expect(create(:user, :staff).can_start_previewing?).to be(false)
    end
  end

  describe "User#can_preview_roles?" do
    it "holds for an admin, also while previewing, and for no other role" do
      expect(admin.can_preview_roles?).to be(true)
      expect(admin.preview_as("regular_user").can_preview_roles?).to be(true)
      %i[staff regular_user volunteer].each { |trait| expect(create(:user, trait).can_preview_roles?).to be(false) }
    end
  end

  describe ".active? and .as_role" do
    it "says whether the session holds a preview, and words \"as <role>\" in the current language" do
      expect(described_class.active?({ previewed_role: "staff" })).to be(true)
      expect(described_class.active?({})).to be(false)
      expect(described_class.as_role("regular_user")).to eq("as a regular user")
      I18n.with_locale(:fr) do
        expect(described_class.as_role("staff")).to eq("en tant que membre du personnel")
        expect(described_class.as_role("regular_user")).to eq("en tant qu'utilisateur régulier")
      end
    end
  end

  describe ".apply" do
    it "applies the session's previewed role and leaves a session without one alone" do
      expect(described_class.apply({ previewed_role: "staff" }, admin).staff?).to be(true)
      expect(described_class.apply({ previewed_role: "staff" }, create(:user, :admin)).admin?).to be(false)
      expect(described_class.apply({}, create(:user, :admin)).admin?).to be(true)
      expect(described_class.apply({ previewed_role: "staff" }, nil)).to be_nil
    end
  end

  describe ".start and .stop" do
    it "keeps the role in the session only and logs both" do
      session = {}
      allow(Rails.logger).to receive(:info).and_call_original

      described_class.start(session, admin, "staff")
      expect(session).to eq(previewed_role: "staff")
      described_class.stop(session, admin)

      expect(session).to eq({})
      %w[started stopped].each do |verb|
        expect(Rails.logger).to have_received(:info)
          .with("[ROLE_PREVIEW] User##{admin.id} #{verb} previewing the site as 'staff'")
      end
      expect(admin.reload.role).to eq("admin")
    end
  end
end
