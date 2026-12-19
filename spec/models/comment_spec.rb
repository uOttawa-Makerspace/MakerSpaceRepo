require "rails_helper"

RSpec.describe Comment, type: :model do
  describe "Association" do
    context "belongs_to" do
      it { should belong_to(:user) }
      it { should belong_to(:repository) }
    end

    context "has_many" do
      it { should have_many(:upvotes) }
      it "dependent destroy: should destroy upvotes if destroyed" do
        comment = create(:comment_with_upvotes)
        expect { comment.destroy }.to change { Upvote.count }.by(
          -comment.upvotes.count
        )
      end
    end
  end

  describe "#count_vote" do
    let(:comment) { create(:comment) }
    let(:bystander) { create(:user, :regular_user) }

    it "adds the votes to the comment's counter and two reputation each to its author, and returns true" do
      other_comment = create(:comment)
      expect(comment.count_vote(3)).to be(true)
      expect([comment.reload.upvote, comment.user.reload.reputation]).to eq([3, 6])
      untouched = [other_comment.reload.upvote, other_comment.user.reload.reputation, bystander.reload.reputation]
      expect(untouched).to eq([0, 0, 0])
    end

    it "takes votes off the same way" do
      comment.count_vote(2)
      expect(comment.count_vote(-2)).to be(true)
      expect([comment.reload.upvote, comment.user.reload.reputation]).to eq([0, 0])
    end

    it "counts the votes when the comment has no author any more" do
      allow(comment).to receive(:user).and_return(nil)
      expect(comment.count_vote(1)).to be(true)
      expect(comment.reload.upvote).to eq(1)
    end

    it "raises, naming the comment, and leaves the author's reputation alone when the comment row is gone" do
      author = comment.user
      Comment.where(id: comment.id).delete_all
      expect { comment.count_vote(1) }.to raise_error(
        ActiveRecord::RecordNotFound,
        "Comment #{comment.id} is gone; the vote was not changed"
      )
      expect(author.reload.reputation).to eq(0)
    end
  end

  describe "Validations" do
    context "presence" do
      it { should validate_presence_of(:content) }

      it "is valid with an author and a repository that are not saved yet" do
        expect(build(:comment)).to be_valid
      end
    end
  end

  # Only a record built in code can miss them: the comment form takes the author from the session and the
  # repository from the page.
  describe "messages for a missing author or repository" do
    {
      en: ["User must exist", "Repository must exist"],
      fr: ["User doit exister", "Repository doit exister"]
    }.each do |locale, messages|
      it "names both in #{locale}" do
        comment = Comment.new(content: "Nice work")
        I18n.with_locale(locale) { comment.validate }
        I18n.with_locale(locale) { expect(comment.errors.full_messages).to eq(messages) }
      end
    end
  end

  describe "a comment whose author or repository is deleted later" do
    it "can still be saved" do
      comment = create(:comment)
      comment.user.soft_delete!
      comment.repository.update!(deleted: true)
      expect(comment.reload.update(content: "Edited")).to be(true)
    end
  end
end
