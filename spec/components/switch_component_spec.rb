# frozen_string_literal: true

require "rails_helper"

RSpec.describe SwitchComponent, type: :component do
  def render_switch(checked: false, **options)
    render_inline(described_class.new(url: "/locker_rentals/7/toggle_contacted", name: :contacted, checked: checked,
                                      label: "Contacted, locker 12", **options))
  end

  it "has no id, as a record can be in two tables, and is not restored by the browser on a reload" do
    render_switch

    expect(page).to have_css("input[type='checkbox'][autocomplete='off']:not([id])")
  end

  it "sends the state of the box to its address, a 0 when it is not ticked" do
    render_switch

    action = "/locker_rentals/7/toggle_contacted"
    box = "input[type='checkbox'][name='contacted'][value='1']"
    expect(page).to have_css("form[action='#{action}'] input[name='_method'][value='patch']", visible: :all)
    expect(page).to have_css("form input[type='hidden'][name='contacted'][value='0'] + #{box}", visible: :all)
    expect(page).to have_css("#{box}:not([checked])")
  end

  # The markup of the "contacted" switch of the locker pages, as it was drawn before the component was shared.
  it "is drawn as this markup when ticked" do
    render_switch(checked: true)

    markup = rendered_content.gsub(/<input type="hidden" name="authenticity_token"[^>]*>/, "")
    expect(markup.gsub(/>\s*</, ">\n<").strip).to eq(<<~HTML.gsub(/>\s*</, ">\n<").strip)
      <form action="/locker_rentals/7/toggle_contacted" accept-charset="UTF-8" method="post">
      <input type="hidden" name="_method" value="patch" autocomplete="off" />
      <div class="form-check form-switch m-0">
      <input name="contacted" type="hidden" value="0" autocomplete="off" />
      <input autocomplete="off" class="form-check-input" aria-label="Contacted, locker 12" onchange="this.form.requestSubmit()" type="checkbox" value="1" checked="checked" name="contacted" />
      </div>
      </form>
    HTML
  end

  it "takes the attributes of a page on its form and refuses what is not one" do
    render_switch(data: { row: "7" }, class: "d-inline-block")

    expect(page).to have_css("form.d-inline-block[data-row='7']")
    expect { render_switch(colour: "red") }.to raise_error(ArgumentError, /colour/)
  end
end
