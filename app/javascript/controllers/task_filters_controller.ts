import { Controller } from "@hotwired/stimulus";

// The search box and the space, category and certification filters of the
// volunteer task index. Every filter is checked, then combined: a card shows
// only when it matches the search text (anywhere), the space and category
// (exactly) and at least one of the chosen certifications (by part of its
// name). Empty filters match.
interface Filters {
  query: string;
  space: string;
  category: string;
  certs: string[];
}

export default class extends Controller<HTMLElement> {
  static targets = ["search", "space", "category", "certs"];

  declare readonly hasSearchTarget: boolean;
  declare readonly searchTarget: HTMLInputElement;
  declare readonly hasSpaceTarget: boolean;
  declare readonly spaceTarget: HTMLSelectElement;
  declare readonly hasCategoryTarget: boolean;
  declare readonly categoryTarget: HTMLSelectElement;
  declare readonly hasCertsTarget: boolean;
  declare readonly certsTarget: HTMLSelectElement;

  filter() {
    const filters = this.#filters();
    this.element.querySelectorAll(".task-item-card-col").forEach((card) => {
      (card as HTMLElement).style.display = cardMatches(card, filters)
        ? ""
        : "none";
    });
  }

  #filters() {
    const t = this;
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

function cardAttribute(card: Element, name: string) {
  return (card.getAttribute(name) || "").toLowerCase();
}

function cardMatches(card: Element, filters: Filters) {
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
