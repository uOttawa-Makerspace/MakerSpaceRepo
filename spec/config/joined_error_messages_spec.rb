# frozen_string_literal: true

require "rails_helper"

# What the examples below read.
module JoinedErrorMessages
  # A read of an error's messages, and the two ways they were glued by hand.
  READ = Regexp.union(/\bfull_messages(?:_for)?\b/, /\bmessages_for\b/, /&:full_message\)/,
                      /\berrors&?\.(?:to_a|messages)\b/, /\berrors\[[^\]\n]*\]/, /\berrors\b[^\n]*?&:message\)/,
                      /\berrors\b[^\n]*?\bmap\s*\{[^\n]*?\b(?:full_)?message\b[^\n]*?\}/)
  GLUE = /\s*&?\.(?:join|to_sentence)\b/
  # Further calls on what was read, on the same line or on the next ones.
  CHAIN = /(?:\([^()\n]*\))?(?:\s*&?\.(?!join\b|to_sentence\b)\w+[?!]?(?:\([^()\n]*\))?)*/

  # Files that may still do it: how many joins each holds, and why nobody reads them as an alert.
  ALLOWED = {
    "app/controllers/staff_dashboard_controller.rb" => [1, "change_space's JSON answer, which the staff app reads"],
    "app/models/job_order.rb" => [1, "the message of an exception, which is only logged and reported"],
    "app/models/locker_rental/payment_reversals.rb" => [1, "a detail stored with the shop order"],
    "app/models/processed_order.rb" => [1, "the stored last_error of a shop order"]
  }.freeze

  ADVICE = "Write a new join with ErrorSentences. If no person reads the text as an alert, or a join is gone, " \
           "change the file's count and reason in ALLOWED."

  module_function

  # Where each join of error messages ends in the source. A join that two patterns see is counted once.
  def joins(source)
    patterns = [/#{READ}#{CHAIN}#{GLUE}/, /#{READ}[^\n]*?\}#{GLUE}/, *kept_patterns(source)]
    patterns.flat_map { |pattern| source.to_enum(:scan, pattern).map { Regexp.last_match.end(0) } }.uniq
  end

  # For messages kept in a local and glued further down.
  def kept_patterns(source)
    kept = source.scan(/\b([a-z_]\w*) = [^\n]*#{READ}/).flatten.uniq
    kept.map { |name| /(?<![.:\w])#{name}\b#{CHAIN}#{GLUE}/ }
  end

  def files
    Dir.glob("{app,lib,config/initializers}/**/*.{rb,rake,erb}", base: Rails.root.to_s).sort
  end
end

# An alert that names several problems is written by ErrorSentences, which ends each one as a sentence.
# This reads source text. It cannot see messages that a method returns or takes as an argument, or that are held
# in a local variable, unless the line that assigns the local reads them itself; nor a block over several lines.
RSpec.describe "Error messages joined by hand" do
  let(:found) do
    counts = JoinedErrorMessages.files.index_with do |path|
      JoinedErrorMessages.joins(Rails.root.join(path).read).size
    end
    counts.reject { |_, count| count.zero? }
  end

  it "are left only where no person reads them as an alert, as many as listed" do
    expect(JoinedErrorMessages.files.size).to be > 200
    expect(found).to eq(JoinedErrorMessages::ALLOWED.transform_values(&:first)), JoinedErrorMessages::ADVICE
  end

  it "counts every join in a file" do
    source = "a = record.errors.full_messages\na.join\nrecord.errors.full_messages.to_sentence"

    expect(JoinedErrorMessages.joins(source).size).to eq(2)
  end

  [
    'flash[:alert] = record.errors.full_messages.to_sentence',
    'flash[:alert] = record.errors.full_messages.join(", ")',
    'alert: record.errors.full_messages_for(:email).uniq.join(" ")',
    "record.errors\n  .full_messages\n  .join(helpers.tag.br)",
    'record.errors.messages_for(:name).to_sentence',
    'record.errors[:name].join(", ")',
    'record.errors.map(&:full_message).to_sentence',
    "messages = record.errors.full_messages\nalert = messages.join(\", \")",
    "all = records.flat_map { |each| each.errors.full_messages }.to_sentence",
    '<%= @record.errors.full_messages.to_sentence %>',
    'record.errors.map(&:message).join(", ")',
    'record.errors.where(:name).map(&:message).to_sentence',
    'record.errors.map { |error| [error.attribute, error.message] }.join("; ")',
    'record.errors.map { |error| error.full_message }.join(", ")'
  ].each do |source|
    it "is noticed in #{source.inspect}" do
      expect(JoinedErrorMessages.joins(source)).not_to be_empty
    end
  end

  [
    'ErrorSentences.of(record)',
    'ErrorSentences.join(record.errors.full_messages_for(:email))',
    "render json: { errors: record.errors.full_messages }",
    "render json: { errors: record.errors.map(&:message) }",
    'user_errors.map { |error| error["message"] }.join(", ")',
    '<% record.errors.full_messages.each do |message| %>'
  ].each do |source|
    it "is not seen in #{source.inspect}" do
      expect(JoinedErrorMessages.joins(source)).to be_empty
    end
  end
end
