# frozen_string_literal: true

require "rails_helper"

# The comment area on a repository page, used in a browser: the Trix box and
# its Post button, the vote arrows and the author's delete button.
RSpec.describe "Repository comments in the browser", type: :system, skip_bullet: true do
  let(:owner) { create(:user, :regular_user) }
  let(:reader) { create(:user, :regular_user) }
  let!(:repository) { create(:repository, owner: owner, title: "Talky", users: [owner]) }
  # The page is opened by the stored "<id>.<title>" address, as the create action leaves it.
  let(:repository_page) { repository.store_id_slug! && repository_path(owner.username, repository.slug) }
  let(:highlighted) { "rgb(25, 193, 165)" }

  def vote_button(comment, direction)
    index = direction == :up ? 1 : 2
    find(".comment:has(.upvote-#{comment.id}) .comment-upvote form:nth-of-type(#{index}) button")
  end

  def stored_vote(user, comment)
    Upvote.find_by(user_id: user.id, comment_id: comment.id)&.downvote
  end

  it "posts what is typed in the rich text box and shows it with its author" do
    log_in_as(reader, to: repository_page)
    wait_for_app_js
    find("trix-editor").click.send_keys("Nice lamp, how long did it take?")
    click_button "Post"

    expect_flash("The comment was successfully posted.")
    expect(page).to have_css("#comment-container .comment-content", text: "Nice lamp, how long did it take?")
    expect(page).to have_css("#comment-container .comment-header", text: reader.username)
    comment = repository.comments.sole
    expect(comment.user_id).to eq(reader.id)
    expect(comment.content).to include("Nice lamp, how long did it take?")
  end

  it "lets the author delete their own comment after confirming" do
    comment = create(:comment, repository: repository, user: reader, username: reader.username, content: "Delete me")
    log_in_as(reader, to: repository_page)
    wait_for_app_js
    expect(page).to have_css(".comment-content", text: "Delete me")

    button = find(".comment .comment-header form button.text-danger")
    page.execute_script("arguments[0].scrollIntoView({ behavior: 'instant', block: 'center' })", button)
    accept_confirm { button.click }

    expect_flash("Comment deleted succesfully")
    expect(page).to have_no_css(".comment-content", text: "Delete me")
    expect(Comment.exists?(comment.id)).to be(false)
  end

  it "shows no delete button on someone else's comment" do
    create(:comment, repository: repository, user: reader, username: reader.username, content: "Not yours")
    log_in_as(owner, to: repository_page)
    expect(page).to have_css(".comment-content", text: "Not yours")
    expect(page).to have_no_css(".comment .comment-header form button.text-danger")
  end

  describe "the vote arrows" do
    let!(:comment) do
      create(:comment, repository: repository, user: reader, username: reader.username, content: "Vote on me")
    end
    let(:voter) { create(:user, :regular_user) }

    before do
      log_in_as(voter, to: repository_page)
      wait_for_app_js
    end

    it "casts an up vote, switches it to a down vote and takes the down vote back" do
      vote_button(comment, :up).click
      expect(page).to have_css(".upvote-#{comment.id}", text: "1")
      expect(vote_button(comment, :up)[:style]).to include(highlighted)
      expect(stored_vote(voter, comment)).to be(false)

      vote_button(comment, :down).click
      expect(page).to have_css(".upvote-#{comment.id}", text: "-1")
      expect(vote_button(comment, :down)[:style]).to include(highlighted)
      expect(vote_button(comment, :up)[:style]).not_to include(highlighted)
      expect(stored_vote(voter, comment)).to be(true)

      vote_button(comment, :down).click
      expect(page).to have_css(".upvote-#{comment.id}", text: "0")
      expect(vote_button(comment, :down)[:style]).not_to include(highlighted)
      expect(stored_vote(voter, comment)).to be_nil
      expect(comment.reload.upvote).to eq(0)
    end
  end

  it "refuses a vote on the voter's own comment" do
    comment = create(:comment, repository: repository, user: reader, username: reader.username, content: "Mine")
    log_in_as(reader, to: repository_page)
    wait_for_app_js
    vote_button(comment, :up).click
    expect_flash("You cannot vote on your own comment")
    expect(comment.reload.upvote).to eq(0)
    expect(stored_vote(reader, comment)).to be_nil
  end
end
