# frozen_string_literal: true

require "rails_helper"

RSpec.describe BadgeComponent, type: :component do
  def badge(...)
    render_inline(described_class.new(...))
    page.find("span.badge")
  end

  # Written out here, not read from the component, so a changed recipe fails.
  recipes = {
    solid: {
      neutral: "badge text-bg-secondary",
      accent: "badge text-bg-primary",
      info: "badge text-bg-info",
      success: "badge text-bg-success",
      warning: "badge text-bg-warning",
      danger: "badge text-bg-danger"
    },
    soft: {
      neutral: "badge bg-secondary-subtle text-body-secondary border border-secondary-subtle",
      accent: "badge bg-primary-subtle text-primary border border-primary-subtle",
      info: "badge bg-info-subtle text-info-emphasis border border-info-subtle",
      success: "badge bg-success-subtle text-success border border-success-subtle",
      warning: "badge bg-warning-subtle text-warning-emphasis border border-warning-subtle",
      danger: "badge bg-danger-subtle text-danger border border-danger-subtle"
    },
    muted: {
      neutral: "badge bg-body-secondary text-body-secondary border border-secondary-subtle"
    }
  }

  it "has a recipe here for every kind of every look, and draws every kind both solid and soft" do
    expect(described_class::LOOKS.transform_values(&:keys)).to eq(recipes.transform_values(&:keys))
    expect(recipes[:soft].keys).to eq(recipes[:solid].keys)
  end

  recipes.each do |look, kinds|
    kinds.each do |kind, classes|
      it "draws a #{look} #{kind} badge as a span with its text and no other attribute" do
        element = badge("Open", kind: kind, look: look)

        expect(element.text).to eq("Open")
        expect(element.native.attributes.keys).to eq(["class"])
        expect(element[:class]).to eq(classes)
      end
    end
  end

  it "is solid unless another look is asked for" do
    expect(badge("3", kind: :success)[:class]).to eq("badge text-bg-success")
  end

  {
    { pill: true } => "rounded-pill",
    { small: true } => "small",
    { uppercase: true } => "text-uppercase",
    { aligned: true } => "d-inline-flex align-items-center gap-1",
    { padding: :medium } => "py-1 px-2",
    { padding: :large } => "px-3 py-2"
  }.each do |option, classes|
    it "adds #{classes} for #{option}" do
      expect(badge("x", kind: :info, **option)[:class]).to eq("badge text-bg-info #{classes}")
    end
  end

  it "combines the options in one badge" do
    element = badge("x", kind: :neutral, look: :muted, pill: true, small: true, uppercase: true, aligned: true,
                         padding: :large)

    expect(element[:class]).to eq(
      "#{recipes[:muted][:neutral]} rounded-pill small text-uppercase d-inline-flex align-items-center gap-1 px-3 py-2"
    )
  end

  it "takes a number as its text, zero included" do
    expect(badge(0, kind: :neutral).text).to eq("0")
  end

  it "takes the block as its text when there is no argument" do
    render_inline(described_class.new(kind: :success)) { '<i class="fa-check"></i> Done'.html_safe }

    expect(page).to have_css("span.badge > i.fa-check")
    expect(page.find("span.badge").text.squish).to eq("Done")
  end

  ["the argument", "the block"].each do |source|
    it "escapes text from #{source} that is not marked safe" do
      hostile = "<script>alert(1)</script> & <b>x</b>"

      if source == "the argument"
        render_inline(described_class.new(hostile, kind: :info))
      else
        render_inline(described_class.new(kind: :info)) { hostile }
      end

      expect(page).to have_no_css("script")
      expect(page).to have_no_css("b")
      expect(page.find("span.badge").text).to eq(hostile)
    end
  end

  it "raises for an unknown kind, naming the component and the kinds it knows" do
    known = ":neutral, :accent, :info, :success, :warning, :danger"

    expect { described_class.new("x", kind: :purple) }
      .to raise_error(KeyError, /BadgeComponent has no solid kind :purple\. It knows #{known}\./)
  end

  it "raises for an unknown look, naming the component and the looks it knows" do
    expect { described_class.new("x", kind: :info, look: :made_up) }
      .to raise_error(KeyError, /BadgeComponent has no look :made_up\. It knows :solid, :soft, :muted\./)
  end

  it "raises for an unknown padding, naming the component and the paddings it knows" do
    expect { described_class.new("x", kind: :info, padding: :huge) }
      .to raise_error(KeyError, /BadgeComponent has no padding :huge\. It knows nil, :medium, :large\./)
  end

  (BadgeComponent::LOOKS[:solid].keys - [:neutral]).each do |kind|
    it "raises for a muted #{kind} badge: muted is neutral only" do
      expect { described_class.new("x", kind: kind, look: :muted) }
        .to raise_error(KeyError, /BadgeComponent has no muted kind :#{kind}\. It knows :neutral\./)
    end
  end

  it "raises for an unknown option, naming it and what a page may pass" do
    expect { described_class.new("x", kind: :info, rounded: true) }
      .to raise_error(ArgumentError, /BadgeComponent takes no rounded\..*id, title, role, data/)
  end

  it "raises for a misspelt switch and writes nothing of it into the page" do
    expect { described_class.new("x", kind: :info, pil: true) }.to raise_error(ArgumentError, /takes no pil\./)
  end

  it "takes a layout class after its own" do
    expect(badge("x", kind: :info, pill: true, class: "ms-1")[:class]).to eq("badge text-bg-info rounded-pill ms-1")
  end

  it "does not take a colour as a class, and says which options hold it" do
    expect { described_class.new("x", kind: :info, class: "ms-1 bg-danger") }
      .to raise_error(ArgumentError, /"bg-danger" is not a layout class for BadgeComponent\./)
  end

  it "takes the attributes of a plain tag, data from the page included" do
    element = badge("x", kind: :info, id: "count", title: "Waiting", data: { search_target: "total" })

    expect([element[:id], element[:title], element["data-search-target"]]).to eq(["count", "Waiting", "total"])
  end

  describe "href" do
    def linked(href)
      render_inline(described_class.new("x", kind: :info, href: href))
      page.find(".badge")
    end

    ["/users/1", "/search?q=a", "#top", "?page=2", "https://example.com/a", "HTTP://example.com",
     "mailto:a@example.com", "tel:+16135550100"].each do |href|
      it "draws a link without an underline to #{href}" do
        element = linked(href)

        expect([element.tag_name, element[:href]]).to eq(["a", href])
        expect(element[:class]).to eq("badge text-bg-info text-decoration-none")
      end
    end

    [nil, "", "javascript:alert(1)", " javascript:alert(1)", "JavaScript:alert(1)", "java\tscript:alert(1)",
     "\njavascript:alert(1)", "data:text/html,x", "vbscript:x"].each do |href|
      it "draws a plain label, without raising, for #{href.inspect}" do
        element = linked(href)

        expect([element.tag_name, element[:href], element.text]).to eq(["span", nil, "x"])
        expect(element[:class]).to eq("badge text-bg-info")
      end
    end

    ["//other.example", "//other.example/a", "/\\other.example", "/\t/other.example",
     "/\n/other.example"].each do |href|
      it "draws a plain label for #{href.inspect}, which a browser reads as another site" do
        element = linked(href)

        expect([element.tag_name, element[:href]]).to eq(["span", nil])
      end
    end

    it "links the root of this site" do
      expect(linked("/")[:href]).to eq("/")
    end

    it "takes a path marked safe" do
      expect(linked("/a".html_safe)[:href]).to eq("/a")
    end

    [false, ["users", 1], Object.new, URI("https://example.com"), :root].each do |href|
      it "raises for an href of class #{href.class}" do
        expect { described_class.new("x", kind: :info, href: href) }
          .to raise_error(ArgumentError, /BadgeComponent takes a String or nil as href, not #{href.class}/)
      end
    end

    it "keeps the link's own attributes and layout classes" do
      render_inline(described_class.new("x", kind: :info, href: "/a", target: "_blank", rel: "noopener",
                                                 class: "text-truncate"))

      expect(page).to have_css("a.badge.text-truncate[href='/a'][target='_blank'][rel='noopener']")
    end
  end
end
