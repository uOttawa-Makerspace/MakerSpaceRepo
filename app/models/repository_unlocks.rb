# frozen_string_literal: true

# The private projects this session has opened by typing their password: for each, its id and a short digest of the
# stored password hash. This class is the only reader and writer of its session key.
class RepositoryUnlocks
  SESSION_KEY = :unlocked_repositories
  # A plain list of ids under this key opens nothing and is removed when met.
  OLD_SESSION_KEY = :authorized_repo_ids
  # The session is a cookie of at most 4096 bytes. An entry is about 30 bytes of JSON, under 50 once encrypted and
  # encoded, so a full list takes under 1500 bytes and leaves the rest to everything else. The oldest entry is
  # dropped first, and its password is asked for again.
  LIMIT = 30
  DIGEST_LENGTH = 16

  def initialize(session)
    @session = session
    session.delete(OLD_SESSION_KEY)
  end

  def remember(repository)
    others = entries.reject { |id, _| id == repository.id }
    @session[SESSION_KEY] = [*others, [repository.id, digest(repository.password)]].last(LIMIT)
  end

  def unlocked?(repository)
    fits?(entries.to_h[repository.id], repository.password)
  end

  # The ids of the projects that are still open, read with one query.
  def ids
    typed = entries.to_h
    stored = Repository.where(id: typed.keys).pluck(:id, :password)
    stored.filter_map { |id, password| id if fits?(typed[id], password) }
  end

  private

  def fits?(typed_digest, password)
    password.present? && typed_digest == digest(password)
  end

  def digest(password)
    Digest::SHA256.hexdigest(password).first(DIGEST_LENGTH)
  end

  # What the session holds, leaving out anything that is not an id with a digest.
  def entries
    Array.wrap(@session[SESSION_KEY]).select { |entry| entry in [Integer, String] }
  end
end
