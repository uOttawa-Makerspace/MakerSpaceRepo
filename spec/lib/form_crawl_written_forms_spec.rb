# frozen_string_literal: true

require "rails_helper"

# How spec/support/form_crawl.rb notices a form inside a form.
RSpec.describe FormCrawl::WrittenForms do
  def written(body) = described_class.count("<!DOCTYPE html><html><body>#{body}</body></html>")

  it "counts every form tag, also one inside another form, in either case" do
    expect(written("<form><p>One</p></form><FORM></FORM>")).to eq(2)
    expect(written("<form><div><form></form></div></form>")).to eq(2)
    expect(written("<table><tr><form><td></td></form></tr></table>")).to eq(1)
  end

  it "counts none in an empty answer, as a redirect has" do
    expect(described_class.count("")).to eq(0)
  end

  it "leaves out scripts, comments, attributes and other tags" do
    expect(written('<script>"<form>"</script><SCRIPT>"<form>"</SCRIPT >')).to eq(0)
    expect(written('<!-- <form> --><div title="<form>"></div><formula></formula>')).to eq(0)
  end
end
