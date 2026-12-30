import { Controller } from "@hotwired/stimulus";

// What a calendar controller does with the marker.
interface SavingCalendar {
  saved(): void;
}

// The marker a calendar dialog's Turbo Stream answer leaves on the page: it
// tells the calendar of the page that the dialog saved (the calendar closes it
// and fetches its events again), then removes itself. The calendar controllers
// are downloaded on demand: Stimulus connects the outlet of a calendar whose
// controller arrives after the marker, and the marker waits for it. A page
// without a calendar has nothing to tell. With `reveal` the message the answer
// came with is brought into the window.
export default class extends Controller<HTMLElement> {
  static outlets = ["admin-calendar", "unavailabilities-calendar"];
  static values = { reveal: Boolean };
  declare readonly revealValue: boolean;
  declare readonly hasAdminCalendarOutlet: boolean;
  declare readonly hasUnavailabilitiesCalendarOutlet: boolean;

  connect() {
    if (!this.hasAdminCalendarOutlet && !this.hasUnavailabilitiesCalendarOutlet)
      this.element.remove();
  }

  adminCalendarOutletConnected(calendar: SavingCalendar) {
    this.tell(calendar);
  }

  unavailabilitiesCalendarOutletConnected(calendar: SavingCalendar) {
    this.tell(calendar);
  }

  tell(calendar: SavingCalendar) {
    calendar.saved();
    // At once: the page asks for smooth scrolling.
    if (this.revealValue)
      this.element.parentElement?.scrollIntoView({
        block: "center",
        behavior: "instant",
      });
    this.element.remove();
  }
}
