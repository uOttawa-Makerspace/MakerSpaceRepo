# frozen_string_literal: true

require "rails_helper"

# The "write, then flash the outcome" step shared by controller actions: a notice when the write
# succeeded, otherwise the sentence at the i18n key followed by the record's validation messages.
RSpec.describe FlashWrite do
  let(:record) { User.new.tap { |user| user.errors.add(:base, "Refused for the spec") } }
  let(:other_record) { User.new.tap { |user| user.errors.add(:base, "The copy was refused") } }

  def host_of(controller_class)
    controller_class.new.tap { |controller| controller.request = ActionDispatch::TestRequest.create }
  end

  def flash_of(host) = host.send(:flash).to_hash

  describe "#write_flash" do
    let(:host) { host_of(ApplicationController) }

    it "flashes the notice when the write succeeds" do
      host.send(:write_flash, record, "errors.training.exam_not_deleted", "Done") { true }
      expect(flash_of(host)).to eq("notice" => "Done")
    end

    it "flashes the sentence and the validation messages when the write fails" do
      host.send(:write_flash, record, "errors.training.exam_not_deleted", "Done") { false }
      expect(flash_of(host)).to eq("alert" => "The exam was not deleted. Refused for the spec")
    end

    it "flashes the sentence in French for a French request" do
      I18n.with_locale(:fr) { host.send(:write_flash, record, "errors.training.exam_not_deleted", "Fait") { false } }
      expect(flash_of(host)).to eq("alert" => "L'examen n'a pas été supprimé. Refused for the spec")
    end
  end

  describe "#write_flash in the admin area" do
    let(:host) { host_of(AdminAreaController) }

    before { allow(Rails.error).to receive(:report).and_call_original }

    it "reports a database refusal before flashing it" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_deleted", "Gone", destroy: true) do
        raise ActiveRecord::InvalidForeignKey, "fk refused"
      end
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(ActiveRecord::InvalidForeignKey),
        hash_including(handled: true, context: hash_including(source: "write_flash",
                                                              key: "errors.admin.time_periods.not_deleted"))
      )
      expect(flash_of(host)["alert"]).not_to include("fk refused")
    end

    it "does not report a write refused by validation" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_updated", "Saved") do
        raise ActiveRecord::RecordInvalid, other_record
      end
      expect(Rails.error).not_to have_received(:report)
    end

    it "flashes the notice when the write succeeds" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_updated", "Saved") { true }
      expect(flash_of(host)).to eq("notice" => "Saved")
    end

    it "flashes the admin sentence and the validation messages when the write fails" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_updated", "Saved") { false }
      expect(flash_of(host)).to eq("alert" => "The time period was not updated. Refused for the spec")
    end

    it "names the messages of the record that raised RecordInvalid" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_updated", "Saved") do
        raise ActiveRecord::RecordInvalid, other_record
      end
      expect(flash_of(host)).to eq("alert" => "The time period was not updated. The copy was refused")
    end

    it "says the record is still in use when the database refuses a delete" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_deleted", "Gone", destroy: true) do
        raise ActiveRecord::InvalidForeignKey
      end
      expect(flash_of(host))
        .to eq("alert" => "The time period was not deleted. Other records still use it, so it was left as it is.")
    end

    it "says a referenced record is missing when the database refuses a save" do
      host.send(:write_flash, record, "errors.admin.time_periods.not_updated", "Saved") { raise ActiveRecord::InvalidForeignKey }
      expect(flash_of(host)).to eq(
        "alert" => "The time period was not updated. " \
                   "A record it refers to no longer exists. Reload the page and try again."
      )
    end
  end

  describe "#save_form" do
    let(:host) do
      host_of(AdminAreaController).tap { |controller| controller.set_response!(ActionDispatch::Response.new) }
    end

    before { allow(Rails.error).to receive(:report).and_call_original }

    it "reports a database refusal as its own" do
      host.send(:save_form, :new, "errors.admin.job_services.not_created", "Saved", to: "/settings") do
        raise ActiveRecord::InvalidForeignKey
      end

      expect(Rails.error).to have_received(:report).with(
        an_instance_of(ActiveRecord::InvalidForeignKey),
        hash_including(context: hash_including(source: "save_form"))
      )
    end
  end
end
