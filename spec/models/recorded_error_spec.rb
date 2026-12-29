# frozen_string_literal: true

require "rails_helper"

RSpec.describe RecordedError do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 11, 10, 12) }

  around { |example| travel_to(now) { example.run } }

  def recorded(at:, reference: "3f2a9c1e", user: nil)
    described_class.create!(reference: reference, request_id: "#{reference}-7b64", error_class: "RuntimeError",
                            message: "boom", source: "static_pages#home", http_method: "GET", path: "/",
                            user: user, handled: false, occurred_at: at)
  end

  def controller_double(request, loaded_user: nil)
    double("controller", request: request, controller_path: "things", action_name: "update", loaded_user: loaded_user)
  end

  describe ".record!" do
    let(:request) do
      ActionDispatch::Request.new(Rack::MockRequest.env_for("/things/7?token=secret", method: "PATCH"))
        .tap { |r| r.request_id = "3f2a9c1e-7b64-4d0e-9a1f-5c8e2b7d4a10" }
    end
    let(:controller) { controller_double(request) }

    it "keeps the first line of the message, shortened, and the path without its query string" do
      long = "#{'x' * 300}\nsecond line"
      row = described_class.record!(RuntimeError.new(long), controller: controller, handled: true)
      expect(row.message.length).to eq(RecordedError::MESSAGE_LENGTH)
      expect(row.message).not_to include("second line")
      expect(row).to have_attributes(reference: "3f2a9c1e", path: "/things/7", http_method: "PATCH",
                                     source: "things#update", user_id: nil, occurred_at: now)
    end

    it "keeps an empty message and a message with invalid UTF-8" do
      expect(described_class.record!(RuntimeError.new(""), controller: controller, handled: true).message).to eq("")
      bad = described_class.record!(RuntimeError.new("bad \xFF byte".dup.force_encoding("UTF-8")),
                                    controller: controller, handled: true)
      expect(bad.message).to start_with("bad ")
    end

    it "shortens a very long path" do
      long = ActionDispatch::Request.new(Rack::MockRequest.env_for("/#{'a' * 600}")).tap { |r| r.request_id = "abc" }
      row = described_class.record!(RuntimeError.new("boom"), controller: controller_double(long), handled: false)
      expect(row.path.length).to eq(RecordedError::PATH_LENGTH)
      expect(row.reference).to eq("abc")
    end

    it "takes the user the request already loaded, and never looks one up" do
      user = create(:user)
      loaded = controller_double(request, loaded_user: user)
      expect(described_class.record!(RuntimeError.new("boom"), controller: loaded, handled: true).user).to eq(user)

      not_loaded = controller_double(request)
      not_loaded.define_singleton_method(:current_user) { raise "the recorder must not look the user up" }
      queries = capture_queries do
        described_class.record!(RuntimeError.new("boom"), controller: not_loaded, handled: true)
      end
      expect(described_class.newest_first.first.user_id).to be_nil
      expect(queries.grep(/users/)).to be_empty
    end

    it "records no user for a controller without a loaded user (the error page) or a guest" do
      bare = double("controller", request: request, controller_path: "things", action_name: "update")
      expect(described_class.record!(RuntimeError.new("boom"), controller: bare, handled: true).user_id).to be_nil
      guest = controller_double(request, loaded_user: User.new)
      expect(described_class.record!(RuntimeError.new("boom"), controller: guest, handled: true).user_id).to be_nil
    end

    it "still records the error, without a user, when reading the user fails" do
      broken = controller_double(request)
      allow(broken).to receive(:loaded_user).and_raise(NoMethodError, "broken")
      allow(Rails.logger).to receive(:warn)
      row = described_class.record!(RuntimeError.new("boom"), controller: broken, handled: true)
      expect(row).to be_persisted
      expect(row.user_id).to be_nil
      expect(Rails.logger).to have_received(:warn).with("RecordedError could not read the user: NoMethodError: broken")
    end

    it "records an error that happened before any controller ran as from the middleware, with no user" do
      error_page = ErrorsController.new.tap { |c| c.set_request!(request) }
      row = described_class.record!(RuntimeError.new("boom"), controller: error_page, handled: false)
      expect(row).to have_attributes(source: "middleware", user_id: nil, path: "/things/7")
    end

    describe "a database connectivity error" do
      [
        ActiveRecord::ConnectionNotEstablished.new("down"),
        ActiveRecord::ConnectionTimeoutError.new("pool"),
        ActiveRecord::DatabaseConnectionError.new("host"),
        ActiveRecord::ConnectionFailed.new("lost")
      ].each do |error|
        it "records nothing and runs no SQL for #{error.class}" do
          queries = capture_queries do
            expect(described_class.record!(error, controller: controller, handled: true)).to be_nil
          end
          expect(queries).to be_empty
          expect(described_class.count).to eq(0)
        end
      end

      it "records nothing for an error caused by a lost PG connection" do
        wrapped = begin
          begin
            raise PG::ConnectionBad, "server closed the connection"
          rescue PG::ConnectionBad
            raise ActiveRecord::StatementInvalid, "wrapped"
          end
        rescue ActiveRecord::StatementInvalid => e
          e
        end
        expect(described_class.record!(wrapped, controller: controller, handled: true)).to be_nil
        expect(described_class.record!(PG::UnableToSend.new("gone"), controller: controller, handled: true)).to be_nil
        expect(described_class.count).to eq(0)
      end

      it "still records any other database error" do
        expect(described_class.record!(ActiveRecord::StatementInvalid.new("bad sql"), controller: controller,
                                                                                       handled: true)).to be_persisted
      end
    end

    it "writes under a short statement timeout and puts the caller's back" do
      seen = nil
      allow(described_class).to receive(:create!).and_wrap_original do |original, *args, **kwargs|
        seen = described_class.connection.select_value("SHOW statement_timeout")
        original.call(*args, **kwargs)
      end
      described_class.transaction do
        described_class.connection.execute("SET LOCAL statement_timeout = '7s'")
        described_class.record!(RuntimeError.new("boom"), controller: controller, handled: true)
        expect(described_class.connection.select_value("SHOW statement_timeout")).to eq("7s")
      end
      expect(seen).to eq(RecordedError::WRITE_TIMEOUT)
    end

    describe "the per-minute limit" do
      it "records up to PER_MINUTE errors a minute, then skips and logs each skipped one" do
        freeze_time
        recorded(at: 2.minutes.ago)
        (RecordedError::PER_MINUTE - 1).times { recorded(at: 30.seconds.ago) }
        expect(described_class.record!(RuntimeError.new("boom"), controller: controller, handled: true)).to be_persisted

        allow(Rails.logger).to receive(:warn)
        expect(described_class.record!(RuntimeError.new("boom"), controller: controller, handled: true)).to be_nil
        expect(described_class.count).to eq(RecordedError::PER_MINUTE + 1)
        expect(Rails.logger).to have_received(:warn)
          .with("RecordedError limit of #{RecordedError::PER_MINUTE} a minute reached: 3f2a9c1e not recorded")
      end
    end
  end

  describe ".lookup" do
    it "finds the errors of a reference, ignoring spaces around it, and from a full request id" do
      match = recorded(at: 1.hour.ago)
      recorded(at: 1.hour.ago, reference: "aaaaaaaa")
      expect(described_class.lookup(" 3f2a9c1e ")).to contain_exactly(match)
      expect(described_class.lookup("3f2a9c1e-7b64-4d0e")).to contain_exactly(match)
      expect(described_class.lookup("nothing1")).to be_empty
    end

    it "lists the latest LATEST_COUNT, newest first, without a reference" do
      older = recorded(at: 2.hours.ago, reference: "older000")
      newer = recorded(at: 1.hour.ago, reference: "newer000")
      expect(described_class.lookup(nil).to_a).to eq([newer, older])
      expect(described_class.lookup("  ").to_a).to eq([newer, older])
      stub_const("RecordedError::LATEST_COUNT", 1)
      expect(described_class.lookup("").to_a).to eq([newer])
    end
  end

  describe ".purge_old!" do
    it "deletes only rows older than 30 days, in batches, and finds nothing more the second time" do
      3.times { recorded(at: 31.days.ago) }
      edge = recorded(at: 30.days.ago + 1.minute)
      recent = recorded(at: 1.day.ago)
      expect(described_class.purge_old!(batch_size: 2)).to eq(3)
      expect(described_class.pluck(:id)).to contain_exactly(edge.id, recent.id)
      expect(described_class.purge_old!).to eq(0)
    end
  end

  it "keeps the row and drops the user when the user row is deleted" do
    user = create(:user)
    row = recorded(at: Time.current, user: user)
    described_class.connection.execute("DELETE FROM users WHERE id = #{user.id}")
    expect(row.reload.user_id).to be_nil
  end
end
