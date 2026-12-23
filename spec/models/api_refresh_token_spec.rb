# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApiRefreshToken, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user) }

  describe ".digest" do
    it "is the SHA-256 of the value as text" do
      expect(described_class.digest("abc")).to eq(Digest::SHA256.hexdigest("abc"))
      expect(described_class.digest(123)).to eq(Digest::SHA256.hexdigest("123"))
      expect(described_class.digest(nil)).to eq(Digest::SHA256.hexdigest(""))
    end
  end

  describe ".issue!" do
    it "stores the moment of issue, both expiries and the user's token_version" do
      user.update_columns(token_version: 3)
      freeze_time do
        token = described_class.issue!(user).reload
        expect(token).to have_attributes(created_at: Time.current, last_used_at: Time.current,
                                         expires_at: 30.days.from_now, family_expires_at: 90.days.from_now,
                                         token_version: 3, revoked_at: nil, replaced_by_id: nil)
      end
    end

    it "continues a family under the cap it is given, and expires no later than that cap" do
      freeze_time do
        family = SecureRandom.uuid
        token = described_class.issue!(user, family: family, family_expires_at: 1.day.from_now).reload
        expect(token).to have_attributes(
          family_id: family,
          family_expires_at: 1.day.from_now,
          expires_at: 1.day.from_now
        )
      end
    end

    it "is dated at the moment it is told it is issued" do
      at = Time.utc(2026, 11, 2, 12)
      expect(described_class.issue!(user, now: at).reload).to have_attributes(created_at: at, last_used_at: at)
    end

    it "gives every new login its own family" do
      expect(described_class.issue!(user).family_id).not_to eq(described_class.issue!(user).family_id)
    end

    it "refuses a family without its cap, saying so, and stores nothing" do
      expect { described_class.issue!(user, family: SecureRandom.uuid) }
        .to raise_error(ArgumentError, "family_expires_at is required with family")
      expect(described_class.count).to eq(0)
    end

    it "keeps 255 characters of the user agent, and none for a blank one" do
      expect(described_class.issue!(user, user_agent: "a" * 300).reload.user_agent).to eq("#{'a' * 252}...")
      expect(described_class.issue!(user, user_agent: "b" * 255).reload.user_agent).to eq("b" * 255)
      expect(described_class.issue!(user, user_agent: "  ").reload.user_agent).to be_nil
      expect(described_class.issue!(user).reload.user_agent).to be_nil
    end

    it "stores only the SHA-256 digest of a 32-byte token and exposes the raw value once" do
      token = described_class.issue!(user, user_agent: "Mozilla")
      raw = token.raw_token
      expect(Base64.urlsafe_decode64(raw).bytesize).to eq(32)
      expect(token.token_digest).to eq(Digest::SHA256.hexdigest(raw))
      expect(described_class.find(token.id).raw_token).to be_nil
      expect(token.token_digest).not_to include(raw)
      expect(token).to have_attributes(user_id: user.id, token_version: user.token_version, user_agent: "Mozilla")
      expect(token.family_id).to match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
    end

    it "expires in 30 days" do
      now = Time.current
      expect(described_class.issue!(user, now: now).expires_at).to be_within(1.second).of(now + 30.days)
    end

    it "has a unique digest index" do
      token = described_class.issue!(user)
      expect { described_class.create!(token.attributes.except("id")) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe ".find_by_raw" do
    it "finds by digest" do
      token = described_class.issue!(user)
      expect(described_class.find_by_raw(token.raw_token)).to eq(token)
    end

    it "returns nil for blank, unknown and non-string input" do
      # The symbol reads as a live token, so only text may be looked up.
      symbol = described_class.issue!(user).raw_token.to_sym
      [nil, "", "nope", ["x"], { a: 1 }, symbol].each { |raw| expect(described_class.find_by_raw(raw)).to be_nil }
    end
  end

  # What the refresh endpoint does with a presented token: find, then rotate!.
  describe "presenting a token (find_by_raw + rotate!)",
           mutant_expression: ["ApiRefreshToken", "ApiRefreshToken#rotate!", "ApiRefreshToken.find_by_raw"] do
    def present(raw) = described_class.find_by_raw(raw)&.rotate!

    it "rotates a live token" do
      token = described_class.issue!(user)
      expect(present(token.raw_token)).to be_a(described_class)
    end

    it "refuses an expired token" do
      token = described_class.issue!(user, now: 31.days.ago)
      expect(present(token.raw_token)).to be_nil
    end

    it "refuses a revoked token without a successor, and does not touch the family" do
      first = described_class.issue!(user)
      sibling = described_class.issue!(user, family: first.family_id, family_expires_at: first.family_expires_at)
      first.update!(revoked_at: Time.current)
      expect(present(first.raw_token)).to be_nil
      expect(sibling.reload.revoked_at).to be_nil
    end

    it "refuses a stale token_version" do
      token = described_class.issue!(user)
      user.update_columns(token_version: user.token_version + 1)
      expect(present(token.raw_token)).to be_nil
    end

    it "refuses soft-deleted and inactive users" do
      token = described_class.issue!(user)
      User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
      expect(present(token.raw_token)).to be_nil
      User.unscoped.where(id: user.id).update_all(deactivated_at: nil, deleted: true)
      expect(present(token.raw_token)).to be_nil
    end

    context "replay of an already rotated token" do
      include ActiveSupport::Testing::TimeHelpers

      let!(:first) { described_class.issue!(user) }
      let!(:second) { first.rotate! }
      let!(:other_family) { described_class.issue!(user) }

      it "within 30 seconds raises RefreshInProgress and revokes nothing" do
        travel_to(29.seconds.from_now) do
          expect { present(first.raw_token) }.to raise_error(described_class::RefreshInProgress)
        end
        expect(second.reload.revoked_at).to be_nil
        expect(described_class.find_by_raw(second.raw_token).rotate!).to be_present
      end

      it "after 30 seconds is theft: nil, and the whole family is revoked" do
        travel_to(31.seconds.from_now) do
          expect(present(first.raw_token)).to be_nil
        end
        expect(second.reload.revoked_at).to be_present
        expect(present(second.raw_token)).to be_nil
        expect(other_family.reload.revoked_at).to be_nil
      end

      it "inside the window but after the family was logged out is just refused (no 409)" do
        second.revoke_family!
        expect(present(first.raw_token)).to be_nil
      end
    end
  end

  describe "#rotate!" do
    it "revokes itself and issues a successor in the same family" do
      first = described_class.issue!(user)
      second = first.rotate!(user_agent: "UA")
      expect(first.reload).to have_attributes(replaced_by_id: second.id)
      expect(first.revoked_at).to be_present
      expect(second.family_id).to eq(first.family_id)
      expect(second.raw_token).to be_present
      expect(second.raw_token).not_to eq(first.raw_token)
      expect(second.user_agent).to eq("UA")
      expect(described_class.find_by_raw(second.raw_token)).to eq(second)
    end

    it "slides the expiry but never past 90 days from the family's first login" do
      first = described_class.issue!(user, now: 80.days.ago)
      first.update!(expires_at: first.family_expires_at) # as if renewed by earlier rotations
      second = first.rotate!
      expect(second.expires_at).to be_within(1.second).of(first.family_expires_at)
      expect(second.family_expires_at).to eq(first.family_expires_at)
      expect(second.expires_at).to be < 11.days.from_now
    end

    it "sets the cap once, at the first login, and keeps it when older rows are pruned" do
      first = described_class.issue!(user, now: 80.days.ago)
      expect(first.family_expires_at).to be_within(1.second).of(first.created_at + 90.days)
      first.update!(expires_at: first.family_expires_at)
      second = first.rotate!
      described_class.where(id: first.id).delete_all # a prune removed the oldest row
      third = second.rotate!
      expect(third.family_expires_at).to eq(first.family_expires_at)
      expect(third.expires_at).to be <= first.family_expires_at
    end

    it "refuses to continue a family without its cap" do
      first = described_class.issue!(user)
      expect { described_class.issue!(user, family: first.family_id) }.to raise_error(ArgumentError)
    end

    it "slides by 30 days when the cap is far away" do
      freeze_time
      first = described_class.issue!(user, now: 10.days.ago)
      expect(first.rotate!.expires_at).to eq(30.days.from_now)
    end

    it "returns nil for a token past the family cap (its expiry is capped by the invariant)" do
      first = described_class.issue!(user, now: 100.days.ago)
      expect(first.expires_at).to be <= first.family_expires_at
      expect(first.rotate!).to be_nil
    end

    it "has the database refuse a token past its family cap even when validations are skipped" do
      first = described_class.issue!(user)
      expect do
        described_class.transaction(requires_new: true) { first.update_columns(expires_at: first.family_expires_at + 1.day) }
      end.to raise_error(ActiveRecord::StatementInvalid, /check/i)
      expect do
        described_class.transaction(requires_new: true) { described_class.where(id: first.id).update_all(family_expires_at: 1.day.ago) }
      end.to raise_error(ActiveRecord::StatementInvalid, /check/i)
    end

    it "refuses to persist a token that outlives its family cap" do
      first = described_class.issue!(user)
      first.expires_at = first.family_expires_at + 1.day
      expect(first).not_to be_valid
      expect(first.errors[:expires_at]).to be_present
    end

    it "returns nil for a revoked token without a successor" do
      first = described_class.issue!(user)
      first.update!(revoked_at: Time.current)
      expect(first.rotate!).to be_nil
    end

    it "treats a second rotation of the same token, after the grace window, as a replay and revokes the family" do
      first = described_class.issue!(user)
      stale = described_class.find(first.id)
      successor = first.rotate!
      travel_to(31.seconds.from_now) { expect(stale.rotate!).to be_nil }
      expect(successor.reload.revoked_at).to be_present
    end

    it "treats a replay inside the grace window as theft when the family cap has passed (no live token left)" do
      first = described_class.issue!(user)
      stale = described_class.find(first.id)
      successor = first.rotate!
      past = 1.second.ago
      described_class.where(family_id: first.family_id).update_all(family_expires_at: past, expires_at: past)
      expect(stale.rotate!).to be_nil # not RefreshInProgress: nothing is usable any more
      expect(successor.reload.revoked_at).to be_present
    end

    it "treats a replay inside the grace window as theft when the only live row is stale on token_version" do
      first = described_class.issue!(user)
      stale = described_class.find(first.id)
      successor = first.rotate!
      user.update_columns(token_version: 9)
      expect(stale.rotate!).to be_nil
      expect(successor.reload.revoked_at).to be_present
    end

    it "treats a grace-window replay as theft when the user was deactivated" do
      first = described_class.issue!(user)
      stale = described_class.find(first.id)
      successor = first.rotate!
      User.unscoped.where(id: user.id).update_all(deactivated_at: Time.current)
      expect(stale.rotate!).to be_nil
      expect(successor.reload.revoked_at).to be_present
    end

    it "decides the grace outcome in SQL without instantiating the family's rows" do
      first = described_class.issue!(user)
      successor = first.rotate!
      stale = described_class.find(first.id)
      loaded = []
      callback = ->(*, payload) { loaded << payload[:class_name] if payload[:class_name] == "ApiRefreshToken" }
      ActiveSupport::Notifications.subscribed(callback, "instantiation.active_record") do
        expect(stale.send(:replay_outcome)).to eq(:in_progress)
      end
      expect(loaded).to be_empty
      expect(successor).to be_present
    end

    it "stamps the old token as revoked and last used at the moment its successor is issued" do
      first = described_class.issue!(user, now: 10.days.ago)
      successor = first.rotate!
      expect(first.reload.revoked_at).to eq(successor.reload.created_at)
      expect(first.last_used_at).to eq(first.revoked_at)
    end

    it "refuses a logged-out token without touching the rest of its family" do
      first = described_class.issue!(user)
      sibling = described_class.issue!(user, family: first.family_id, family_expires_at: first.family_expires_at)
      first.update!(revoked_at: Time.current)
      expect(first.rotate!).to be_nil
      expect(sibling.reload.revoked_at).to be_nil
    end

    it "raises RefreshInProgress for a second rotation inside the grace window" do
      first = described_class.issue!(user)
      stale = described_class.find(first.id)
      successor = first.rotate!
      expect { stale.rotate! }.to raise_error(described_class::RefreshInProgress)
      expect(successor.reload.revoked_at).to be_nil
    end

    it "returns nil for a token pruned since it was looked up" do
      first = described_class.issue!(user)
      described_class.where(id: first.id).delete_all
      expect(first.rotate!).to be_nil
    end

    it "returns nil when the token_version moved on" do
      first = described_class.issue!(user)
      user.update_columns(token_version: 5)
      expect(first.rotate!).to be_nil
    end
  end

  describe "#revoked? and #expired?" do
    it "says true or false for revoked" do
      token = described_class.issue!(user)
      expect(token.revoked?).to be(false)
      token.revoked_at = Time.current
      expect(token.revoked?).to be(true)
    end

    it "counts the moment of expiry as expired, now and at a given time" do
      freeze_time
      token = described_class.issue!(user)
      expect(token.expired?).to be(false)
      expect(token.expired?(30.days.from_now - 1.second)).to be(false)
      expect(token.expired?(30.days.from_now)).to be(true)
      travel_to token.expires_at
      expect(token.expired?).to be(true)
    end
  end

  describe "#usable?" do
    let(:token) { described_class.issue!(user) }

    it "is true for a live token, and judged at the time it is given" do
      expect(token.usable?).to be(true)
      expect(token.usable?(31.days.from_now)).to be(false)
    end

    it "is false once revoked" do
      token.update!(revoked_at: Time.current)
      expect(token.usable?).to be(false)
    end

    it "is false past its family cap, even if its own expiry says otherwise" do
      token.family_expires_at = 1.second.ago
      expect(token.usable?).to be(false)
    end

    it "is false for a stale token_version and for a deactivated user" do
      token
      user.update_columns(token_version: user.token_version + 1)
      expect(token.usable?).to be(false)
      user.update_columns(token_version: token.token_version)
      User.where(id: user.id).update_all(deactivated_at: Time.current)
      expect(token.reload.usable?).to be(false)
    end
  end

  describe "#expires_within_family_cap" do
    it "allows an expiry at the cap and names the fault one second past it" do
      token = described_class.issue!(user)
      token.expires_at = token.family_expires_at
      expect(token).to be_valid
      token.expires_at = token.family_expires_at + 1.second
      expect(token).not_to be_valid
      expect(token.errors.details[:expires_at]).to eq([{ error: :after_family_cap }])
    end

    it "says nothing about the cap when either time is missing" do
      [{ expires_at: nil }, { family_expires_at: nil }].each do |missing|
        token = described_class.issue!(user)
        token.assign_attributes(missing)
        token.valid?
        expect(token.errors[:expires_at]).to be_empty, missing.inspect
      end
    end
  end

  describe ".prune!" do
    let(:now) { Time.utc(2026, 11, 2, 12) }

    def row(**columns)
      described_class.issue!(user, now: now).tap { |token| token.update_columns(columns) if columns.any? }
    end

    def ended(at) = { expires_at: at, family_expires_at: now + 1.day }

    it "deletes what can no longer matter and returns how many rows went" do
      cutoff = now - 7.days
      gone = [
        row(expires_at: cutoff - 1.second, family_expires_at: cutoff - 1.second),
        row(**ended(cutoff - 1.second)),
        row(revoked_at: cutoff - 1.second)
      ]
      successor = row
      kept = [
        successor,
        row(**ended(cutoff)),
        row(revoked_at: cutoff),
        row(revoked_at: cutoff - 1.day, replaced_by_id: successor.id),
        row(expires_at: cutoff, family_expires_at: cutoff)
      ]

      expect(described_class.prune!(now: now)).to eq(gone.size)
      expect(described_class.pluck(:id)).to match_array(kept.map(&:id))
    end

    it "prunes as of the current time when none is given" do
      travel_to(now)
      row(revoked_at: now - 8.days)
      live = row
      expect(described_class.prune!).to eq(1)
      expect(described_class.pluck(:id)).to eq([live.id])
    end
  end

  describe "revocation helpers",
           mutant_expression: ["ApiRefreshToken", "ApiRefreshToken.lock_family!", "ApiRefreshToken.revoke_family!",
                               "ApiRefreshToken.revoke_all_for!"] do
    it ".lock_family! locks only live rows, not the rotated ones kept for theft detection" do
      first = described_class.issue!(user)
      second = first.rotate!
      expect(described_class.lock_family!(first.family_id)).to eq([second.id])
    end

    it ".lock_family! locks no other family's rows" do
      mine = described_class.issue!(user)
      described_class.issue!(user)
      expect(described_class.lock_family!(mine.family_id)).to eq([mine.id])
    end

    it "leaves the time of an earlier revocation alone, for a family and for a user" do
      earlier = Time.utc(2026, 11, 1, 12)
      old = described_class.issue!(user)
      old.update_columns(revoked_at: earlier)
      described_class.revoke_family!(old.family_id)
      expect(old.reload.revoked_at).to eq(earlier)
      described_class.revoke_all_for!(user.id)
      expect(old.reload.revoked_at).to eq(earlier)
    end

    it "stamps the time it is given" do
      at = Time.utc(2026, 11, 3, 9)
      one = described_class.issue!(user)
      other = described_class.issue!(user)
      described_class.revoke_family!(one.family_id, now: at)
      described_class.revoke_all_for!(user.id, now: at + 1.hour)
      expect([one, other].map { |t| t.reload.revoked_at }).to eq([at, at + 1.hour])
    end

    it ".revoke_family! revokes only that family's live tokens" do
      a = described_class.issue!(user)
      b = described_class.issue!(user, family: a.family_id, family_expires_at: a.family_expires_at)
      c = described_class.issue!(user)
      described_class.revoke_family!(a.family_id)
      expect([a, b, c].map { |t| t.reload.revoked_at.present? }).to eq([true, true, false])
    end

    it ".revoke_all_for! revokes every token of the user only" do
      mine = [described_class.issue!(user), described_class.issue!(user)]
      theirs = described_class.issue!(create(:user))
      described_class.revoke_all_for!(user.id)
      expect(mine.map { |t| t.reload.revoked_at }).to all(be_present)
      expect(theirs.reload.revoked_at).to be_nil
    end
  end

  describe "state changing between authenticate and rotate!",
           mutant_expression: ["ApiRefreshToken", "ApiRefreshToken#rotate!", "ApiRefreshToken#usable?"] do
    let(:token) { described_class.issue!(user) }

    it "does not mint tokens when a password change lands in between (revoked by the change)" do
      found = described_class.find_by_raw(token.raw_token)
      found.user # association loaded and cached before the change
      User.find(user.id).store_new_password!("Brand-new-pw-123!")
      expect(found.rotate!).to be_nil
      expect(described_class.where(user_id: user.id).where(revoked_at: nil)).to be_empty
    end

    it "uses the CURRENT token_version even when nothing revoked the row (bump without revocation)" do
      found = described_class.find_by_raw(token.raw_token)
      found.user
      User.where(id: user.id).update_all("token_version = token_version + 1")
      expect(found.rotate!).to be_nil
      expect(described_class.where(user_id: user.id).count).to eq(1)
    end

    it "sees a deactivation that lands in between" do
      found = described_class.find_by_raw(token.raw_token)
      found.user
      User.where(id: user.id).update_all(deactivated_at: Time.current)
      expect(found.rotate!).to be_nil
    end
  end
end
