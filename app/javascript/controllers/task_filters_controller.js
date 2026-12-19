import { Controller } from "@hotwired/stimulus";

// The search box and the space, category and certification filters of the
// volunteer task index. Every filter is checked, then combined: a card shows
// only when it matches the search text (anywhere), the space and category
// (exactly) and at least one of the chosen certifications (by part of its
// name). Empty filters match.
export default class extends Controller {
  static targets = ["search", "space", "category", "certs"];

  filter() {
    const filters = this.#filters();
    this.element.querySelectorAll(".task-item-card-col").forEach((card) => {
      /** @type {HTMLElement} */ (card).style.display = cardMatches(
        card,
        filters,
      )
        ? ""
        : "none";
    });
  }

  #filters() {
    const t = /** @type {any} */ (this);
    return {
      query: t.hasSearchTarget ? t.searchTarget.value.toLowerCase().trim() : "",
      space: t.hasSpaceTarget ? t.spaceTarget.value.toLowerCase() : "",
      category: t.hasCategoryTarget ? t.categoryTarget.value.toLowerCase() : "",
      certs: t.hasCertsTarget
        ? [...t.certsTarget.options]
            .filter((o) => o.selected)
            .map((o) => o.value)
        : [],
    };
  }
}

function cardAttribute(card, name) {
  return (card.getAttribute(name) || "").toLowerCase();
}

function cardMatches(card, filters) {
  const certs = cardAttribute(card, "data-certifications");
  return [
    !filters.query ||
      cardAttribute(card, "data-searchable-text").includes(filters.query),
    !filters.space || cardAttribute(card, "data-space") === filters.space,
    !filters.category ||
      cardAttribute(card, "data-category") === filters.category,
    filters.certs.length === 0 ||
      filters.certs.some((cert) => certs.includes(cert.toLowerCase())),
  ].every(Boolean);
}
