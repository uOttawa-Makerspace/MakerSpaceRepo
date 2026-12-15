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
