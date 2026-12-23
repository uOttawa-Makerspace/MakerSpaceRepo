# frozen_string_literal: true

# Checks every mail job any example queues: none may be given a token, so that a new caller cannot pass one without
# a spec failing. An example that queues a ready token on purpose is tagged :queues_ready_token.
module MailJobTokens
  # What a token looks like in a string: a signed message (every token_for, verifier and signed id of the app), a
  # JWT, or a link with a token in it.
  SHAPES = [%r{[\w+/=-]{16,}--\h{40,}}, /eyJ[\w-]+\.[\w-]+\.[\w-]+/, /token=/i].freeze

  class << self
    # The token-like strings queued since the last clear.
    def queued = @queued ||= []

    def token?(string) = SHAPES.any? { |shape| string.match?(shape) }

    # The token-like strings in a job's arguments. A record is queued as its id, so it holds none.
    def in(value)
      case value
      when String then token?(value) ? [value] : []
      when Hash then value.values.flat_map { |item| self.in(item) }
      when Array then value.flat_map { |item| self.in(item) }
      else []
      end
    end

    def record(jobs)
      jobs.grep(ApplicationMailDeliveryJob).each { |job| queued.concat(self.in(job.arguments)) }
    end
  end
end

# Every way of queueing a job, whatever the queue adapter.
ActiveSupport::Notifications.subscribe(/\Aenqueue(_at|_all)?\.active_job\z/) do |event|
  MailJobTokens.record(event.payload[:jobs] || [event.payload[:job]])
end

RSpec.configure do |config|
  config.before(:each) { MailJobTokens.queued.clear }

  config.after(:each) do |example|
    next if example.metadata[:queues_ready_token]

    expect(MailJobTokens.queued).to eq([]), "a mail job was given a token: pass a MailedLink request instead"
  end
end
