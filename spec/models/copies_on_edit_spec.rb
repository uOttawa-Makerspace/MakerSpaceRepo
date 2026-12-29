require "rails_helper"

RSpec.describe CopiesOnEdit do
  include ActiveSupport::Testing::TimeHelpers

  before { freeze_time }

  def live_names(model) = model.not_deleted.order(:id).pluck(:name)

  shared_examples "a row copied on edit" do
    it "keeps the old row, marked deleted and renamed, and saves the edit as a new live row" do
      result = record.update(changed_attributes)

      expect(result).to be_a(described_class_under_test).and have_attributes(is_deleted: false, name: "Edited")
      expect(record.reload).to have_attributes(is_deleted: true, name: "#{original_name} (copy #{Time.now.to_i})")
      expect(live_names(described_class_under_test)).to eq(["Edited"])
    end

    it "changes the row itself when only is_deleted is set" do
      expect { record.update(is_deleted: true) }.not_to change(described_class_under_test, :count)

      expect(record.reload).to have_attributes(is_deleted: true, name: original_name)
    end

    it "answers true from update_or_draft when saved, yielding nothing" do
      expect { |block| expect(record.update_or_draft(changed_attributes, &block)).to be(true) }.not_to yield_control

      expect(live_names(described_class_under_test)).to eq(["Edited"])
    end

    it "answers false from update_or_draft when refused, yielding what was typed with the errors" do
      drafts = []

      expect(record.update_or_draft(changed_attributes.merge(name: "")) { |draft| drafts << draft }).to be(false)

      expect(drafts).to contain_exactly(have_attributes(changed_attributes.merge(name: "", id: nil)))
      expect(drafts.first.errors.full_messages).to include("Name This field is required.")
      expect(live_names(described_class_under_test)).to eq([original_name])
    end

    it "raises through update! when the copy is invalid, leaving the old row live and untouched" do
      expect { record.update!(name: "") }.to raise_error(ActiveRecord::RecordInvalid)

      expect(record.reload).to have_attributes(is_deleted: false, name: original_name)
      expect(live_names(described_class_under_test)).to eq([original_name])
    end
  end

  describe JobOption do
    let(:described_class_under_test) { JobOption }
    let!(:record) { create(:job_option, name: "Polish") }
    let(:original_name) { "Polish" }
    let(:changed_attributes) { { name: "Edited", fee: 9 } }

    it_behaves_like "a row copied on edit"

    # The old row's new name is taken (two edits of one row in the same second), so the old row is refused.
    context "when the old row cannot be marked deleted" do
      before { create(:job_option, name: "Polish (copy #{Time.now.to_i})", is_deleted: true) }

      it "refuses the edit: false with the reason, one live row, the old row unchanged" do
        expect(record.update(changed_attributes)).to be(false)

        expect(record.errors.full_messages).to include(/Name/)
        expect(live_names(JobOption)).to eq(["Polish"])
        expect(JobOption.count).to eq(2)
        expect(JobOption.find(record.id)).to have_attributes(is_deleted: false, name: "Polish", fee: 5)
      end

      it "yields a draft of the edit from update_or_draft, with the old row's errors" do
        drafts = []

        expect(record.update_or_draft(changed_attributes) { |draft| drafts << draft }).to be(false)

        expect(drafts).to contain_exactly(have_attributes(name: "Edited", fee: 9, id: nil))
        expect(drafts.first.errors.full_messages).to include(/Name/)
      end

      it "raises through update!" do
        expect { record.update!(changed_attributes) }.to raise_error(ActiveRecord::RecordInvalid)
        expect(live_names(JobOption)).to eq(["Polish"])
      end
    end
  end

  describe JobService do
    let(:described_class_under_test) { JobService }
    let!(:record) { create(:job_service, name: "Laser") }
    let(:original_name) { "Laser" }
    let(:changed_attributes) { { name: "Edited", internal_price: 12 } }

    it_behaves_like "a row copied on edit"

    # A file stored before the allowed types were narrowed makes the old row invalid; the copy has no attachment.
    context "when the old row cannot be marked deleted" do
      before do
        record.files.attach(io: StringIO.new("hello"), filename: "a.txt", content_type: "text/plain")
        record.files.first.blob.update_columns(content_type: "image/png") # rubocop:disable Rails/SkipsModelValidations
      end

      it "refuses the edit: false with the reason, one live row, the old row unchanged" do
        expect(record.reload.update(changed_attributes)).to be(false)

        expect(record.errors).not_to be_empty
        expect(live_names(JobService)).to eq(["Laser"])
        expect(JobService.count).to eq(1)
        expect(JobService.find(record.id)).to have_attributes(is_deleted: false, name: "Laser", internal_price: 10)
      end
    end
  end
end
