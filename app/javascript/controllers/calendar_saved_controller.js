import { Controller } from "@hotwired/stimulus";

// Stimulus defines the outlet accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  hasAdminCalendarOutlet: boolean,
  hasUnavailabilitiesCalendarOutlet: boolean,
}} */ (/** @type {unknown} */ (Controller));

// The marker a calendar dialog's Turbo Stream answer leaves on the page: it
// tells the calendar of the page that the dialog saved (the calendar closes it
// and fetches its events again), then removes itself. The calendar controllers
// are downloaded on demand: Stimulus connects the outlet of a calendar whose
// controller arrives after the marker, and the marker waits for it. A page
// without a calendar has nothing to tell.
export default class extends TypedController {
  static outlets = ["admin-calendar", "unavailabilities-calendar"];

  connect() {
    if (!this.hasAdminCalendarOutlet && !this.hasUnavailabilitiesCalendarOutlet)
      this.element.remove();
  }

  adminCalendarOutletConnected(calendar) {
    this.tell(calendar);
  }

  unavailabilitiesCalendarOutletConnected(calendar) {
    this.tell(calendar);
  }

  tell(calendar) {
    calendar.saved();
    this.element.remove();
  }
}
