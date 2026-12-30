# frozen_string_literal: true

require "rails_helper"

RSpec.describe CalendarComponent, type: :component do
  def draw(**options, &block)
    options = { controller: "my-calendar", id: "calendar", **options }
    render_inline(described_class.new(**options), &block)
  end

  let(:target) { "data-my-calendar-target" }

  it "draws a hidden container with the status line and the calendar, and a spinner" do
    page = draw

    expect(page.css(".calendar-frame > #calendar_container[hidden][#{target}=container]")).to be_present
    column = "#calendar_container > div > div"
    status = "#{column} > [role=status] > .alert.alert-warning[hidden]"
    expect(page.css("#{status}[#{target}=failures]")).to be_present
    area = "#{column} > .calendar-frame-area"
    expect(page.css("#{area} > #calendar[#{target}=calendar]")).to be_present
    sign = ".calendar-frame-loading[hidden][aria-hidden=true][#{target}=loading]"
    expect(page.css("#{area} > #{sign}")).to be_present
    spinner = page.css(".calendar-frame > #spinner_container.calendar-frame-spinner[#{target}=spinner]")
    expect(spinner.css("> .spinner-border[role=status]")).to be_present
  end

  it "gives the calendar element the words of the page's language" do
    words = I18n.with_locale(:fr) { JSON.parse(draw.at_css("#calendar")["data-calendar-texts"]) }

    expect(words["showAllShifts"]).to eq("Afficher tous les quarts")
  end

  it "takes every id from the page's, so that a page can hold two" do
    ids = draw(id: "second").css("[id]").map { |element| element["id"] }

    expect(ids).to contain_exactly("second", "second_container", "second_spinner")
  end

  it "draws no spinner for a page that has no calendar to draw" do
    expect(draw(drawable: false).css("[#{target}=spinner]")).to be_empty
  end

  it "puts the above slot before the calendar" do
    page = draw { |frame| frame.with_above { "<button>Add</button>".html_safe } }

    column = "#calendar_container > button:first-child + div > div"
    expect(page.css("#{column} > [role=status] + .calendar-frame-area")).to be_present
  end

  it "gives the calendar the whole row when there is no sidebar" do
    expect(draw.css("#calendar_container > .row, #calendar_container .col-md-9")).to be_empty
  end

  it "sets the sidebar slot in a column beside the calendar" do
    page = draw { |frame| frame.with_sidebar { "<p>Staff</p>".html_safe } }

    expect(page.css("#calendar_container > .row > .col-md-3 > p")).to be_present
    beside = "#calendar_container > .row > .col-md-3 + .col-md-9"
    expect(page.css("#{beside} > .calendar-frame-area > #calendar")).to be_present
    expect(page.css(".col-md-9 > [role=status] + .calendar-frame-area")).to be_present
  end

  it "draws the head of a phone over the calendar for a page that asks for it, with its button" do
    views = CalendarPhoneHeadComponent::VIEWS
    expect(draw.css(".calendar-phone-head")).to be_empty
    head = "#calendar_container > .calendar-phone-head:first-child"
    expect(draw(phone_views: views).css(head)).to be_present

    page = draw(phone_views: views) { |frame| frame.with_phone_action { "<button id=add>Add</button>".html_safe } }

    expect(page.css("#{head} .calendar-phone-top > .calendar-phone-buttons > #add")).to be_present
  end

  it "gives the head the views of the page" do
    page = draw(phone_views: { "listWeek" => :list })

    expect(page.css(".calendar-phone-views button").map(&:text)).to eq(%w[List])
  end

  it "takes the page's attributes on the frame, and no unknown option" do
    expect(draw(class: "mt-3").css(".calendar-frame.mt-3")).to be_present
    expect { draw(colour: "red") }.to raise_error(ArgumentError)
  end
end
