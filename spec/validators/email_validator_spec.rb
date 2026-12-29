# frozen_string_literal: true

require "rails_helper"

# Validation reads the per-domain sign-up count but never changes it, so running it again gives the same answer.
RSpec.describe EmailValidator do
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:validator) { described_class.new(attributes: [:email]) }

  before { allow(Rails).to receive(:cache).and_return(store) }

  def errors_for(address)
    record = User.new
    validator.validate_each(record, :email, address)
    record.errors[:email]
  end

  it "gives the same answer every time and leaves the count alone" do
    3.times { expect(errors_for("someone@hotmail.ca")).to eq(["Check your email domain. Did you mean hotmail.com?"]) }
    expect(store.read("email_domain_hotmail.ca")).to be_nil
  end

  it "trusts a near-typo domain once a sign-up has submitted it" do
    described_class.note_sign_up_domain("someone@hotmail.ca")

    expect(errors_for("other@hotmail.ca")).to be_empty
    expect(store.read("email_domain_hotmail.ca")).to eq(1)
  end

  it "counts each sign-up for a domain" do
    2.times { described_class.note_sign_up_domain("someone@yahoo.ca") }
    expect(store.read("email_domain_yahoo.ca")).to eq(2)
  end

  it "notes nothing for an address with no domain" do
    described_class.note_sign_up_domain("")
    described_class.note_sign_up_domain(nil)
    expect(store.exist?("email_domain_")).to be(false)
  end

  it "accepts the well-known providers and unrelated domains, and refuses a malformed address" do
    expect(errors_for("someone@hotmail.com")).to be_empty
    expect(errors_for("someone@example.org")).to be_empty
    expect(errors_for("not-an-address")).to eq(["This email address is not valid"])
  end

  it "skips the hint when asked to" do
    record = User.new
    described_class.new(attributes: [:email], typo_check: false).validate_each(record, :email, "someone@hotmail.ca")
    expect(record.errors[:email]).to be_empty
  end
end

RSpec.describe EmailValidator, "#levenshtein_distance" do
  def distance(first, second)
    described_class.new(attributes: [:email]).levenshtein_distance(first, second)
  end

  it "is the length of the other string when one is empty" do
    expect(distance("", "")).to eq(0)
    expect(distance("", "abc")).to eq(3)
    expect(distance("abc", "")).to eq(3)
  end

  it "is zero for equal strings" do
    expect(distance("gmail.com", "gmail.com")).to eq(0)
  end

  it "counts single insertions, deletions and substitutions" do
    expect(distance("a", "ab")).to eq(1)
    expect(distance("ab", "a")).to eq(1)
    expect(distance("abc", "abd")).to eq(1)
  end

  it "finds the cheapest mix of edits" do
    expect(distance("kitten", "sitting")).to eq(3)
    expect(distance("sunday", "saturday")).to eq(3)
    expect(distance("gmail.com", "gmial.com")).to eq(2)
    expect(distance("flaw", "lawn")).to eq(2)
  end

  it "compares characters, not bytes, and is symmetric" do
    expect(distance("café", "cafe")).to eq(1)
    expect(distance("hotmail.ca", "hotmail.com")).to eq(distance("hotmail.com", "hotmail.ca"))
  end
end
