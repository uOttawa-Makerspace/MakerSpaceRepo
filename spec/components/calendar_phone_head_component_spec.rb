# frozen_string_literal: true

require "rails_helper"

RSpec.describe CalendarPhoneHeadComponent, type: :component do
  def draw(**options, &block)
    render_inline(described_class.new(controller: "my-calendar", **options), &block)
  end

  let(:head) { "[data-controller=calendar-phone-head][data-my-calendar-target=phoneHead]" }

  it "is the frame's head, which tells it what is picked" do
    element = draw.at_css(head)

    expect(element["data-action"]).to eq("calendar-phone-head:choose->my-calendar#choose")
    expect(element["data-calendar-phone-head-today-word-value"]).to eq("today")
  end

  it "has the arrows, the two views and seven days, none of them a submit button" do
    page = draw

    expect(page.css("[aria-label='Previous week'], [aria-label='Next week']").size).to eq(2)
    expect(page.css(".calendar-phone-views button").map(&:text)).to eq(%w[Day List])
    expect(page.css(".calendar-phone-views button").map { |b| b["data-calendar-phone-head-view-param"] })
      .to eq(%w[timeGridDay listWeek])
    expect(page.css("[data-calendar-phone-head-target=day]").size).to eq(7)
    expect(page.css("h2[data-calendar-phone-head-target=month]")).to be_present
    today = page.css("[data-calendar-phone-head-target=todayButton][hidden]")
    expect(today.map { |button| button.text.strip }).to eq(["Today"])
    expect(page.css("button").map { |button| button["type"] }.uniq).to eq(["button"])
    expect(page.css("[role=status].visually-hidden")).to be_present
  end

  it "puts the page's button beside the month" do
    page = draw { "<button id=add>Add</button>".html_safe }

    expect(page.css(".calendar-phone-top > .calendar-phone-buttons > #add")).to be_present
  end

  it "takes the views of a page that has its own" do
    page = draw(views: { "listWeek" => :list })

    expect(page.css(".calendar-phone-views button").map(&:text)).to eq(%w[List])
  end

  it "is in the page's language" do
    page = I18n.with_locale(:fr) { draw }

    expect(page.css(".calendar-phone-views button").map(&:text)).to eq(%w[Jour Liste])
    expect(page.css("[aria-label='Semaine suivante']")).to be_present
    expect(page.at_css(head)["data-calendar-phone-head-today-word-value"]).to eq("aujourd'hui")
    expect(page.css("[data-calendar-phone-head-target=todayButton]").text.strip).to eq("Aujourd'hui")
  end

  it "takes the page's attributes, and no unknown option" do
    expect(draw(class: "mb-2").css(".calendar-phone-head.mb-2")).to be_present
    expect { draw(colour: "red") }.to raise_error(ArgumentError)
  end
end
