require "rails_helper"

RSpec.describe Upvote, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user) }
      it { should belong_to(:comment).without_validating_presence }
    end
  end

  describe "Validations" do
    context "comment_id" do
      subject { create :upvote }
      it { should validate_uniqueness_of(:comment_id).scoped_to(:user_id) }
    end

    context "user" do
      it "is valid with a user and a comment that are not saved yet" do
        expect(build(:upvote)).to be_valid
      end
    end
  end

  describe "methods" do
    context "#voted?" do
      it "should see the voted comment" do
        upvote = create(:upvote)
        expect(Upvote.voted?(upvote.user_id, upvote.comment_id)).to be(true)
      end

      it "should see no voted comment" do
        expect(Upvote.voted?(0, 10_055)).to be(false)
      end

      it "is false for another user's vote on the comment and for the user's vote on another comment" do
        upvote = create(:upvote)
        other_user = create(:user, :regular_user)
        expect(Upvote.voted?(other_user.id, upvote.comment_id)).to be(false)
        expect(Upvote.voted?(upvote.user_id, create(:comment).id)).to be(false)
      end
    end
  end

  describe "saving a vote row directly" do
    it "leaves the comment's counter alone: only cast, switch and retract count" do
      upvote = create(:upvote)
      upvote.update!(downvote: true)
      upvote.destroy
      expect(upvote.comment.reload.upvote).to eq(0)
    end

    it "does not change the counter when a vote is re-pointed to another user" do
      upvote = create(:upvote)
      upvote.update!(user: create(:user, :regular_user))
      expect(upvote.comment.reload.upvote).to eq(0)
    end
  end

  describe ".cast" do
    let(:user) { create(:user, :regular_user) }
    let(:comment) { create(:comment) }

    it "records a downvote as a downvote and counts it as minus one" do
      expect(Upvote.cast(user, comment, true)).to be(true)
      expect([Upvote.sole.downvote, comment.reload.upvote]).to eq([true, -1])
    end

    it "records an upvote as not a downvote" do
      Upvote.cast(user, comment, false)
      expect(Upvote.sole.downvote).to be(false)
    end

    it "records the vote and counts it once" do
      expect(Upvote.cast(user, comment, false)).to be(true)
      expect(comment.reload.upvote).to eq(1)
    end

    it "returns false and counts nothing when the user already voted on the comment" do
      Upvote.cast(user, comment, false)
      expect(Upvote.cast(user, comment, false)).to be(false)
      expect([Upvote.where(user_id: user.id, comment_id: comment.id).count, comment.reload.upvote]).to eq([1, 1])
    end

    it "returns false when the unique index refuses a vote the validation let through" do
      Upvote.cast(user, comment, false)
      allow_any_instance_of(Upvote).to receive(:valid?).and_return(true)
      expect(Upvote.cast(user, comment, true)).to be(false)
      expect(comment.reload.upvote).to eq(1)
    end
  end

  describe "the unique index" do
    it "refuses a second vote by the same user on the same comment" do
      upvote = create(:upvote)
      expect do
        Upvote.new(user_id: upvote.user_id, comment_id: upvote.comment_id).save(validate: false)
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe ".retract" do
    let(:user) { create(:user, :regular_user) }
    let(:comment) { create(:comment) }

    it "takes an upvote back off the counter and a downvote too" do
      Upvote.cast(user, comment, false)
      expect(Upvote.retract(user, comment, false)).to be(true)
      Upvote.cast(user, comment, true)
      expect(Upvote.retract(user, comment, true)).to be(true)
      expect([Upvote.count, comment.reload.upvote]).to eq([0, 0])
    end

    it "takes the vote off the counter by its own weight, up or down" do
      Upvote.cast(user, comment, true)
      Upvote.retract(user, comment, true)
      expect(comment.reload.upvote).to eq(0)
      Upvote.cast(user, comment, false)
      Upvote.retract(user, comment, false)
      expect(comment.reload.upvote).to eq(0)
    end

    it "returns false and changes nothing when the user has no vote" do
      expect(Upvote.retract(user, comment, false)).to be(false)
      expect(comment.reload.upvote).to eq(0)
    end

    it "returns false and keeps the vote when it is of the other kind" do
      Upvote.cast(user, comment, false)
      expect(Upvote.retract(user, comment, true)).to be(false)
      expect([Upvote.count, comment.reload.upvote]).to eq([1, 1])
    end

    it "removes only the user's own vote on that comment" do
      other = create(:user, :regular_user)
      other_comment = create(:comment)
      Upvote.cast(other, comment, false)
      Upvote.cast(user, other_comment, false)
      expect(Upvote.retract(user, comment, false)).to be(false)
      expect(Upvote.count).to eq(2)
    end
  end

  describe ".switch" do
    let(:user) { create(:user, :regular_user) }
    let(:comment) { create(:comment) }

    it "changes only the user's own vote on that comment" do
      other = create(:user, :regular_user)
      other_comment = create(:comment)
      Upvote.cast(other, comment, false)
      Upvote.cast(user, other_comment, false)
      expect(Upvote.switch(user, comment, true)).to be(false)
      expect(Upvote.pluck(:downvote)).to eq([false, false])
      expect(comment.reload.upvote).to eq(1)
    end

    it "leaves the user's votes on other comments as they were" do
      other_comment = create(:comment)
      Upvote.cast(user, comment, false)
      Upvote.cast(user, other_comment, false)
      Upvote.switch(user, comment, true)
      expect(user.upvotes.find_by(comment_id: other_comment.id).downvote).to be(false)
      expect(other_comment.reload.upvote).to eq(1)
    end

    it "keeps the new kind on the vote" do
      Upvote.cast(user, comment, false)
      Upvote.switch(user, comment, true)
      expect(Upvote.sole.downvote).to be(true)
    end

    it "moves the counter by two each way and counts nothing when the vote is already of that kind" do
      Upvote.cast(user, comment, false)
      expect(Upvote.switch(user, comment, true)).to be(true)
      expect(comment.reload.upvote).to eq(-1)
      expect(Upvote.switch(user, comment, true)).to be(false)
      expect(Upvote.switch(user, comment, false)).to be(true)
      expect(comment.reload.upvote).to eq(1)
    end

    it "counts nothing when the user has no vote" do
      expect(Upvote.switch(user, comment, true)).to be(false)
      expect(comment.reload.upvote).to eq(0)
    end
  end

  describe "the author's reputation", mutant_expression: %w[Upvote.cast Upvote.switch Upvote.retract] do
    let(:user) { create(:user, :regular_user) }
    let(:comment) { create(:comment) }
    let(:author) { comment.user }

    it "moves with the vote: 2 for a cast, 4 for a switch, taken back with a retract" do
      Upvote.cast(user, comment, false)
      expect(author.reload.reputation).to eq(2)
      Upvote.switch(user, comment, true)
      expect(author.reload.reputation).to eq(-2)
      Upvote.retract(user, comment, true)
      expect(author.reload.reputation).to eq(0)
    end

    it "is left alone, and so is the vote, when the author's reputation cannot be written" do
      # Stubbed on the author instance this spec holds: no real input makes the increment fail.
      comment.association(:user).target = author
      allow(author).to receive(:increment!).and_raise(ActiveRecord::StatementInvalid)
      expect { Upvote.cast(user, comment, false) }.to raise_error(ActiveRecord::StatementInvalid)
      expect([Upvote.count, comment.reload.upvote]).to eq([0, 0])
    end

    it "rolls back a switch and a retract when the author's reputation cannot be written" do
      Upvote.cast(user, comment, false)
      comment.association(:user).target = author
      allow(author).to receive(:increment!).and_raise(ActiveRecord::StatementInvalid)
      expect { Upvote.switch(user, comment, true) }.to raise_error(ActiveRecord::StatementInvalid)
      expect { Upvote.retract(user, comment, false) }.to raise_error(ActiveRecord::StatementInvalid)
      expect([Upvote.find_by(user: user).downvote, comment.reload.upvote]).to eq([false, 1])
    end

    it "counts the vote when the comment has no author any more" do
      allow(comment).to receive(:user).and_return(nil)
      expect(Upvote.cast(user, comment, false)).to be(true)
      expect(comment.reload.upvote).to eq(1)
    end
  end

  describe "counting with the vote", mutant_expression: %w[Upvote.cast Upvote.switch Upvote.retract] do
    it "does not keep the vote when the counter cannot be written" do
      user = create(:user, :regular_user)
      comment = create(:comment)
      allow(Comment).to receive(:update_counters).and_raise(ActiveRecord::StatementInvalid)
      expect { Upvote.cast(user, comment, false) }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Upvote.count).to eq(0)
    end
  end

  describe "when no comment row is counted", mutant_expression: %w[Upvote.cast Upvote.switch Upvote.retract] do
    let(:user) { create(:user, :regular_user) }
    let(:comment) { create(:comment) }

    it "rolls back a cast" do
      allow(Comment).to receive(:update_counters).and_return(0)
      expect { Upvote.cast(user, comment, false) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Upvote.count).to eq(0)
    end

    it "rolls back a switch and a retract" do
      Upvote.cast(user, comment, false)
      allow(Comment).to receive(:update_counters).and_return(0)

      expect { Upvote.switch(user, comment, true) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Upvote.sole.downvote).to be(false)
      expect { Upvote.retract(user, comment, false) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Upvote.count).to eq(1)
    end
  end

  # Only a record built in code can miss its user: the controllers pass the signed-in user.
  describe "messages for a missing user" do
    { en: ["User must exist"], fr: ["User doit exister"] }.each do |locale, messages|
      it "names the user in #{locale}" do
        record = Upvote.new(comment: create(:comment))
        I18n.with_locale(locale) { record.validate }
        I18n.with_locale(locale) { expect(record.errors.full_messages).to eq(messages) }
      end
    end
  end

  describe "a upvote whose user deleted their account later" do
    it "can still be saved" do
      record = create(:upvote)
      record.user.soft_delete!
      expect(record.reload.update(updated_at: 1.minute.from_now)).to be(true)
    end
  end
end
