# frozen_string_literal: true

require "rails_helper"

# How spec/support/rendered_form.rb reads a page, where reading it as a browser takes some care.
RSpec.describe RenderedForm::Form do
  def forms(html)
    described_class.all(Nokogiri::HTML5(html))
  end

  it "gives a form written between table cells the fields that follow it, up to the next one" do
    read = forms(<<~HTML)
      <table><tbody>
        <tr><form action="/one" method="post"><input type="hidden" name="_method" value="patch"><td><input name="first" value="1"></td></form></tr>
        <tr><form action="/two"><td><input name="second" value="2"></td></form></tr>
      </tbody></table>
      <input name="outside">
    HTML

    expect(read.map(&:pairs)).to eq([[["_method", "patch"], ["first", "1"]], [["second", "2"]]])
    expect(read.first.method).to eq("patch")
  end

  it "ticks, when filling, the check boxes that no hidden field already answers for" do
    form = forms(<<~HTML).first
      <form>
        <input type="checkbox" name="people[]" value="7">
        <input type="hidden" name="shown" value="0"><input type="checkbox" name="shown" value="1">
      </form>
    HTML

    expect(form.pairs).to eq([["shown", "0"]])
    expect(form.pairs { "text" }).to eq([["people[]", "7"], ["shown", "0"]])
  end
end
