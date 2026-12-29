import type { Calendar, CalendarOptions } from "@fullcalendar/core";
import interactionPlugin from "@fullcalendar/interaction";
import listPlugin from "@fullcalendar/list";
import { Controller } from "@hotwired/stimulus";

import { namedDay, today } from "../src/calendar_address.js";
import { calendarTexts, pageCalendar } from "../src/page_calendar.js";
import { serverError } from "../src/request_error";
import type BookingModalController from "./booking_modal_controller";
import type BookingToastController from "./booking_toast_controller";

// A week of a room's bookings (the room and the first day come from the
// address). Selecting a range or pressing Book opens the booking modal for a
// new booking, and clicking a booking opens it there.
export default class extends Controller<HTMLElement> {
  static outlets = ["booking-modal", "booking-toast"];
  declare readonly bookingModalOutlet: BookingModalController;
  declare readonly bookingToastOutlet: BookingToastController;
  declare calendar: Calendar | null;

  connect() {
    this.calendar = pageCalendar(
      this.element,
      this.calendarOptions(new URLSearchParams(window.location.search)),
      interactionPlugin,
      listPlugin,
    );
    this.calendar.render();
  }

  disconnect() {
    this.calendar?.destroy();
    this.calendar = null;
  }

  // Draws the room's bookings again, after the modal saved one.
  refetch() {
    this.calendar!.refetchEvents();
  }

  // The calendar feed failed: show the server's reason when it sent one.
  async showFeedError(error: Error & { response?: Response }) {
    const body = await error?.response?.json?.().catch(() => null);
    if (!this.element.isConnected) return; // the user went on to another page
    const toast = this.bookingToastOutlet;
    toast.show("failedTitle", serverError(body, toast.text("feed")));
  }

  calendarOptions(params: URLSearchParams): CalendarOptions {
    const modal = () => this.bookingModalOutlet;
    return {
      initialDate: namedDay(params, "start") ?? today(),
      height: "auto",
      headerToolbar: {
        left: "prev,today,next",
        center: "",
        right: "book,timeGridWeek",
      },
      customButtons: {
        book: {
          text: calendarTexts(this.element).book,
          click: () => modal().openNew(),
        },
      },
      views: {
        timeGridWeek: {
          dayHeaderFormat: { weekday: "short", day: "numeric", month: "short" },
        },
      },
      allDaySlot: false,
      initialView: "timeGridWeek",
      navLinks: true,
      slotEventOverlap: false,
      slotMinTime: "06:00:00",
      slotMaxTime: "22:00:00",
      selectable: true,
      eventTimeFormat: { hour: "2-digit", minute: "2-digit", hour12: false },
      dayMaxEvents: true,
      eventSources: [
        {
          id: "booked",
          url: `/sub_space_booking/bookings?room=${encodeURIComponent(params.get("room") as string)}`,
          failure: (error) => this.showFeedError(error),
        },
      ],
      select: (range) => modal().openNew(range),
      eventClick: (arg) => modal().openBooking(arg.event),
    };
  }
}
