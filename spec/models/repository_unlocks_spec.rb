# frozen_string_literal: true

require "rails_helper"

RSpec.describe RepositoryUnlocks, mutant_expression: "RepositoryUnlocks*" do
  let(:owner) { create(:user, :regular_user) }
  let!(:secret) { create(:repository, :private, owner: owner, users: [owner]) }
  let(:session) { {} }
  let(:unlocks) { described_class.new(session) }

  it "remembers the project's id and a short digest, never the stored hash" do
    unlocks.remember(secret)
    expect(session[:unlocked_repositories]).to eq([[secret.id, Digest::SHA256.hexdigest(secret.password).first(16)]])
    expect(unlocks.unlocked?(secret)).to be(true)
    expect(unlocks.ids).to eq([secret.id])
  end

  it "keeps the latest entries, one for each project" do
    session[:unlocked_repositories] = Array.new(RepositoryUnlocks::LIMIT) { |number| [secret.id + number + 1, "a" * 16] }
    2.times { unlocks.remember(secret) }

    ids = session[:unlocked_repositories].map(&:first)
    expect(ids.size).to eq(RepositoryUnlocks::LIMIT)
    expect(ids.last).to eq(secret.id)
    expect(ids.first).to eq(secret.id + 2)
  end

  it "removes the old list of ids, which opens nothing" do
    session[:authorized_repo_ids] = [secret.id]
    expect(unlocks.unlocked?(secret)).to be(false)
    expect(unlocks.ids).to eq([])
    expect(session).not_to have_key(:authorized_repo_ids)
  end

  it "takes any odd value in the session as nothing opened, and can write over it" do
    digest = Digest::SHA256.hexdigest(secret.password).first(16)
    odd_values = [nil, 7, "text", true, {}, { secret.id.to_s => digest }, [secret.id], [[secret.id]],
                  [[secret.id.to_s, digest]], [[secret.id, nil]], [[secret.id, digest, "more"]], [nil, [[], {}]]]

    odd_values.each do |value|
      session[:unlocked_repositories] = value
      expect([unlocks.unlocked?(secret), unlocks.ids]).to eq([false, []]), value.inspect
      unlocks.remember(secret)
      expect(unlocks.ids).to eq([secret.id]), value.inspect
    end
  end

  it "opens no project without a stored password" do
    unlocks.remember(secret)
    [nil, ""].each do |stored|
      secret.update_columns(password: stored)
      expect([unlocks.unlocked?(secret), unlocks.ids]).to eq([false, []])
    end
  end
end
