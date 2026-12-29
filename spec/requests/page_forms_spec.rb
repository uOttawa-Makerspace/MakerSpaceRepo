# frozen_string_literal: true

require "rails_helper"

# Every form on the pages the page crawl reaches, sent as a browser would send it, as guest, regular
# user, the owner of the world's records, staff and admin (spec/support/form_crawl.rb). A form may
# send only fields the server uses, no page may put a form inside a form, and no submit or page may
# answer 500. It runs beside the page crawl, not inside it: each role here has extra records and
# changes data, which the crawl's expected answers must not see.
# Tagged for no mutant subject: it takes far longer than mutant's mutation timeout.
RSpec.describe "Forms on every page", type: :request, mutant_expression: [] do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(PageCrawl::Browser::CLOCK) { example.run } }

  def user_for(role)
    return { guest: nil, owner: :owner }.fetch(role) if %i[guest owner].include?(role)

    create(:user, role == :regular ? :regular_user : role)
  end

  def crawl(role)
    stub_shopify_admin!
    allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
    FormCrawl::Run.new(self, user_for(role)).call
  end

  FormCrawl::Expectations::FEWEST_FORMS.each do |role, fewest|
    it "are answered and fully used as #{role}" do
      run = crawl(role)
      complaints = FormCrawl::Expectations.complaints(role, run.findings)
      warn "FORMS #{role} #{run.forms.size}" if ENV["FORMS_COUNT"]

      expect(run.world.failures).to eq({}), "records the crawl could not make: #{run.world.failures}"

      expect(run.forms.size).to be >= fewest
      expect(complaints).to eq([]), complaints.join("\n")
      expect(FormCrawl::Expectations.unsent(role, run.forms)).to eq([])
    end
  end
end
