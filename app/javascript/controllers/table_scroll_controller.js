import { Controller } from "@hotwired/stimulus";

const ATTRIBUTES = ["tabindex", "role", "aria-label"];

// Stimulus defines the value accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  nameValue: string,
}} */ (/** @type {unknown} */ (Controller));

// TableComponent: while the box around its table scrolls sideways, the box is
// a region with a name that the keyboard can reach and scroll. A box that does
// not scroll carries none of this, so it adds no tab stop and nothing for a
// screen reader to announce.
export default class extends TypedController {
  static values = { name: String };

  connect() {
    this.observer = new ResizeObserver(() => this.refresh());
    this.observer.observe(this.element);
    this.observer.observe(this.table);
  }

  disconnect() {
    this.observer.disconnect();
    this.unmark();
  }

  refresh() {
    const box = this.box;
    if (box !== this.marked) this.unmark();
    if (this.scrolls(box)) this.mark(box);
    else this.unmark();
  }

  get table() {
    return this.element.querySelector("table");
  }

  // DataTables puts its search box and page links around the table, so the
  // box that scrolls is then the cell it made for the table.
  get box() {
    return this.table.closest(".dt-layout-table > *") || this.element;
  }

  scrolls(box) {
    return (
      box.scrollWidth > box.clientWidth &&
      getComputedStyle(box).overflowX !== "visible"
    );
  }

  mark(box) {
    box.setAttribute("tabindex", "0");
    box.setAttribute("role", "region");
    box.setAttribute("aria-label", this.nameValue);
    this.marked = box;
  }

  unmark() {
    ATTRIBUTES.forEach((name) => this.marked?.removeAttribute(name));
    this.marked = null;
  }
}
