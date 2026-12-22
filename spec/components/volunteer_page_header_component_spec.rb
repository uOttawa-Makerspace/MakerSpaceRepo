# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerPageHeaderComponent, type: :component do
  def header(**options)
    described_class.new(
      crumbs: [["Volunteers", "/volunteers"], ["Calendar", "/volunteers/calendar"]],
      current: "New shift", icon: "fa-calendar-plus", title: "Add a shift", **options
    )
  end

  it "draws the breadcrumb with links, the volunteer icon on the first one and the current page last" do
    render_inline(header) { |h| h.with_actions { "Go".html_safe } }

    expect(page).to have_css("nav[aria-label='Breadcrumb'] ol.breadcrumb.mb-0.small")
    expect(page.all("li.breadcrumb-item").map { |li| li.text.squish }).to eq(["Volunteers", "Calendar", "New shift"])
    expect(page).to have_link("Volunteers", href: "/volunteers", class: "text-decoration-none")
    expect(page).to have_link("Calendar", href: "/volunteers/calendar")
    expect(page).to have_css("li:nth-child(1) a > i.fa-hand-holding-heart.me-1")
    expect(page).to have_css("li:nth-child(2) a")
    expect(page).to have_no_css("li:nth-child(2) i")
    expect(page).to have_css("li.breadcrumb-item.active.text-primary.fw-medium[aria-current='page']", text: "New shift")
  end

  it "draws the title with its icon, and the subtitle when there is one" do
    render_inline(header) do |h|
      h.with_subtitle { "Pick a day" }
      h.with_actions { "Go".html_safe }
    end

    expect(page).to have_css("h1.h3.fw-bold i.fa-solid.fa-calendar-plus.text-primary + span", text: "Add a shift")
    expect(page).to have_css("p.text-body-secondary.small.mb-0.mt-1", text: "Pick a day")
  end

  it "draws no subtitle line when none is given" do
    render_inline(header) { |h| h.with_actions { "Go".html_safe } }

    expect(page).to have_no_css("p.text-body-secondary")
  end

  it "draws the meta slot in place of the subtitle" do
    render_inline(header) do |h|
      h.with_subtitle { "Pick a day" }
      h.with_meta { '<div class="badges">Open</div>'.html_safe }
      h.with_actions { "Go".html_safe }
    end

    expect(page).to have_css(".badges", text: "Open")
    expect(page).to have_no_css("p.text-body-secondary")
  end

  it "draws the actions as a wrapping group by default" do
    render_inline(header) { |h| h.with_actions { '<a href="/x" class="btn">One</a>'.html_safe } }

    expect(page).to have_css("div.col-12.col-md-auto.d-flex.flex-wrap.gap-2 a.btn", text: "One")
  end

  it "draws the actions for a single button without the flex classes" do
    render_inline(header(actions_layout: :single)) do |h|
      h.with_actions { '<a href="/x" class="btn">One</a>'.html_safe }
    end

    expect(page).to have_css("div.col-12.col-md-auto a.btn", text: "One")
    expect(page).to have_no_css("div.d-flex.flex-wrap")
  end

  it "escapes the title, the crumb labels and the subtitle" do
    component = described_class.new(
      crumbs: [["<b>Tasks</b>", "/t"]], current: "<i>now</i>", icon: "fa-list-check",
      title: "<script>alert(1)</script>"
    )
    render_inline(component) do |h|
      h.with_subtitle { "a & <u>b</u>" }
      h.with_actions { "Go".html_safe }
    end

    expect(page).to have_no_css("script, b, u")
    expect(page).to have_text("<script>alert(1)</script>")
    expect(page).to have_text("<b>Tasks</b>")
    expect(page).to have_text("a & <u>b</u>")
  end

  it "words the breadcrumb label in French" do
    I18n.with_locale(:fr) { render_inline(header) { |h| h.with_actions { "Go".html_safe } } }

    expect(page).to have_css("nav[aria-label=\"#{I18n.t('common.names.breadcrumb', locale: :fr)}\"]")
    expect(I18n.t("common.names.breadcrumb", locale: :fr)).not_to eq("Breadcrumb")
  end

  describe "arguments outside the lists" do
    it "raises for an unknown actions layout" do
      expect { header(actions_layout: :stacked) }.to raise_error(KeyError)
    end

    it "raises for an icon that is not a Font Awesome name" do
      expect do
        described_class.new(crumbs: [], current: "x", icon: "fa-x text-danger", title: "t")
      end.to raise_error(ArgumentError, /unknown icon/)
    end

    it "does not take a class string" do
      expect { header(class: "mt-5") }.to raise_error(ArgumentError)
    end
  end
end
