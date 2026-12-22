# frozen_string_literal: true

require "rails_helper"

RSpec.describe MembershipStatusBadgeComponent, type: :component do
  def badge_for(**attributes)
    render_inline(described_class.new(membership: build_stubbed(:membership, **attributes)))
    page.find("span.badge")
  end

  it "marks a paid membership that has not started as upcoming" do
    badge = badge_for(status: "paid", start_date: 1.day.from_now, end_date: 2.days.from_now)
    expect(badge.text).to eq("Upcoming")
    expect(badge[:class]).to include("text-bg-info")
  end

  it "marks a paid membership that has started and not ended as active" do
    badge = badge_for(status: "paid", start_date: 1.day.ago, end_date: 1.day.from_now)
    expect(badge.text).to eq("Active")
    expect(badge[:class]).to include("text-bg-success")
  end

  it "marks a revoked membership as revoked and an ended one as expired" do
    expect(badge_for(status: "revoked", start_date: 1.day.ago, end_date: 1.day.from_now).text).to eq("Revoked")
    expired = badge_for(status: "paid", start_date: 2.days.ago, end_date: 1.day.ago)
    expect(expired.text).to eq("Expired")
    expect(expired[:class]).to include("text-bg-secondary")
  end

  it "marks an open checkout as pending" do
    badge = badge_for(status: "pending", start_date: nil, end_date: nil)
    expect(badge.text).to eq("Checkout open")
    expect(badge[:class]).to include("text-bg-warning")
  end

  it "marks a checkout that failed or expired as not paid" do
    expect(badge_for(status: "failed", start_date: nil, end_date: nil).text).to eq("Not paid")
    unpaid = badge_for(status: "expired", start_date: nil, end_date: nil)
    expect(unpaid.text).to eq("Not paid")
    expect(unpaid[:class]).to include("text-bg-secondary")
  end

  it "says in French that a membership was revoked, agreeing with the feminine noun" do
    revoked = build_stubbed(:membership, status: "revoked", start_date: 1.day.ago, end_date: 1.day.from_now)
    I18n.with_locale(:fr) { render_inline(described_class.new(membership: revoked)) }
    expect(page.find("span.badge").text).to eq("Révoquée")
  end

  it "says it in French" do
    upcoming = build_stubbed(:membership, status: "paid", start_date: 1.day.from_now, end_date: 2.days.from_now)
    I18n.with_locale(:fr) { render_inline(described_class.new(membership: upcoming)) }
    expect(page).to have_css("span.badge", text: "À venir")
  end
end
