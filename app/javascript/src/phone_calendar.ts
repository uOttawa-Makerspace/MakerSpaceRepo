// The calendar of a page on a phone (below 768px): one day or a list of the
// week, under a head with the week's days (calendar-phone-head controller). The
// same calendar as on a wider window, which gets its week or month back.
import type {
  CalendarApi,
  CalendarOptions,
  DateSelectArg,
} from "@fullcalendar/core";
import type { DateClickArg } from "@fullcalendar/interaction";
import {
  PHONE_DAY,
  PHONE_LIST,
  addressDate,
  keepPlace,
  openingView,
  today,
} from "./calendar_address.js";
import { PhoneList } from "./phone_list.js";
import type { ListedPage } from "./phone_list.js";
import {
  DAY_MS,
  HOUR_MS,
  calendarValue,
  dateValue,
  instantToWall,
  startOfDay,
  wallFromCalendar,
  wallToInstant,
  weekStart,
} from "./wall_time.js";

const NARROW = "(max-width: 767.98px)";

// A finger that leaves the screen further than this from where it came down
// has moved, and tapped nothing.
const SLOP_PX = 10;

// What an open list or menu looks like: a tap that closes one does nothing else.
const OPEN_ABOVE = '.away-button[aria-expanded="true"], .dropdown-menu.show';

// What is used here of the frame's controller.
interface Page extends ListedPage {
  element: HTMLElement;
  calendarTarget: HTMLElement;
  phoneHeadTarget: HTMLElement;
  // the toolbar left on a phone, if any
  phoneToolbar(): CalendarOptions["headerToolbar"];
  // the dialog a chosen time opens; only a page that chooses times has one
  formElement?(): Element;
  // the page moved to the new day by itself: what was asked about the day
  // shown is over
  dayTurned?(): void;
}

// What the head asks for.
export interface Choice {
  view?: string;
  date?: string;
  weeks?: number;
  today?: boolean;
}

// What a feed of a calendar is asked with.
interface Asked {
  start: Date;
  end: Date;
  startStr: string;
  endStr: string;
}

type Feed = (info: Asked, ...rest: unknown[]) => void;

export class PhoneCalendar {
  declare readonly page: Page;
  declare readonly narrow: MediaQueryList;
  declare readonly list: PhoneList;
  declare calendar: CalendarApi | undefined;
  // while the window crosses the border
  declare turning: boolean;
  // whether the calendar is laid out for a phone, and whether it is printing
  declare laidOut: boolean;
  declare printing: boolean;
  // where the finger came down, what was open then, and whether it chose a time
  declare press: { x: number; y: number } | undefined;
  declare openBeneath: boolean;
  declare selected: boolean;
  // whether the click of that touch has come
  declare clicked: boolean;
  // the day to bring to the top of the list, and whether a feed is loading
  declare sought: string | undefined;
  declare busy: boolean;
  // the wait for the next day
  declare timer: ReturnType<typeof setTimeout> | undefined;
  // the views of the calendar's options
  declare views: object;
  // the page's own way to open its form for a time
  declare select: ((info: DateSelectArg) => void) | undefined;
  // what the calendar has when it is not narrow
  declare wide: CalendarOptions;

  constructor(page: Page) {
    this.page = page;
    this.narrow = window.matchMedia(NARROW);
    this.list = new PhoneList(page);
    this.turning = false;
    this.laidOut = false;
    this.clicked = false;
    this.busy = false;
    this.views = {};
    this.printing = false;
    this.openBeneath = false;
    this.selected = false;
    this.wide = {};
  }

  get active() {
    return this.narrow.matches;
  }

  // The page's options, with what a phone adds to them. Nothing here changes
  // what a wider window does.
  options(options: CalendarOptions): CalendarOptions {
    const { datesSet, eventsSet, views, select, loading } = options;
    this.select = select;
    this.wide.initialView = options.initialView;
    this.views = {
      ...views,
      [PHONE_DAY]: { ...views?.[PHONE_DAY], dayHeaders: false },
      [PHONE_LIST]: this.list.options(),
    };
    return {
      ...options,
      ...this.weekFeeds(options),
      views: this.views,
      // FullCalendar says so before it draws what has come
      loading: (busy: boolean) => {
        loading?.(busy);
        this.busy = busy;
        if (!busy) requestAnimationFrame(this.bring);
      },
      datesSet: (info) => {
        datesSet?.(info);
        this.show(info.view.calendar);
      },
      eventsSet: (events) => {
        eventsSet?.(events);
        queueMicrotask(() => this.list.countAgain());
      },
      // a touch held and dragged chooses a time, and is no tap
      select:
        select &&
        ((info) => {
          if (this.interrupted(info.jsEvent)) return this.calendar!.unselect();
          this.selected = true;
          this.open(info);
        }),
      dateClick: select && ((info: DateClickArg) => this.tapped(info)),
    } as CalendarOptions;
  }

  // The page's feeds, asked on a phone for the week of the day shown: its other
  // days, and the list, are then answered from the rows held.
  weekFeeds({ events, eventSources }: CalendarOptions) {
    const byWeek = (source: unknown) => {
      const { events: feed } = source as { events: Feed };
      return {
        ...(source as object),
        events: (info: Asked, ...rest: unknown[]) =>
          feed(this.active ? this.weekInfo(info) : info, ...rest),
      };
    };
    return {
      ...(events ? { events: byWeek(events) } : {}),
      ...(eventSources ? { eventSources: eventSources.map(byWeek) } : {}),
    };
  }

  // The week (from its Sunday) of a date of the calendar, whose UTC fields are
  // Toronto's wall time.
  weekAround(date: Date) {
    const start = weekStart(date.getTime());
    return { start: new Date(start), end: new Date(start + 7 * DAY_MS) };
  }

  weekShown() {
    return this.weekAround(this.calendar!.getDate());
  }

  // What a feed is asked, for the whole week. FullCalendar asks its feeds as it
  // is made, so the dates are written here, ended as it ends them.
  weekInfo(info: Asked) {
    const { start, end } = this.weekAround(info.start);
    const written = (date: Date) =>
      calendarValue(date.getTime()) + info.startStr.slice(19);
    const startStr = written(start);
    const endStr = written(end);
    return { ...info, start, end, startStr, endStr };
  }

  // A tap on a free time chooses an hour from it: by touch, FullCalendar
  // selects only after a long press. A mouse drags, as in the week.
  tapped({ jsEvent, dateStr, allDay, view }: DateClickArg) {
    if (!this.isTap(jsEvent)) return;
    this.open({
      startStr: dateStr,
      endStr: oneHourOn(dateStr, allDay),
      allDay,
      view,
    } as DateSelectArg);
    this.holdClick();
  }

  // FullCalendar reports a tap from a timer, which may run before the browser
  // sends the click of that tap: the click must press nothing in the form just
  // opened. A finger down again is another press.
  holdClick() {
    if (this.clicked) return;
    document.addEventListener("click", this.swallow, true);
    document.addEventListener("pointerdown", this.letClick, true);
  }

  readonly letClick = () => {
    document.removeEventListener("click", this.swallow, true);
    document.removeEventListener("pointerdown", this.letClick, true);
  };

  // a key's click has no count, and is let through
  readonly swallow = (event: Event) => {
    this.letClick();
    if (!(event as MouseEvent).detail) return;
    event.preventDefault();
    event.stopPropagation();
  };

  readonly click = () => {
    this.clicked = true;
  };

  // A held drag the system broke off, or one with a finger still down, chose
  // nothing on a phone.
  interrupted(event: Event | null | undefined) {
    if (!this.active || !event) return false;
    const { touches } = event as TouchEvent;
    return event.type === "touchcancel" || Boolean(touches?.length);
  }

  // A finger lifted where it came down, alone, on a narrow window, which has
  // neither chosen a time by being held nor closed a list or menu. The away
  // bar opens its own list.
  isTap(pointer: Event) {
    if (!this.active || pointer.type !== "touchend") return false;
    if (this.selected || this.openBeneath) return false;
    const touch = pointer as TouchEvent;
    return this.stayedPut(touch) && !(touch.target as Element).closest(".away");
  }

  // No other finger still down, and this one lifted where it came down.
  stayedPut({ touches, changedTouches }: TouchEvent) {
    return !touches?.length && !this.moved(changedTouches?.[0]);
  }

  moved(release: Touch | undefined) {
    if (!this.press || !release) return false;
    const across = release.clientX - this.press.x;
    const down = release.clientY - this.press.y;
    return Math.hypot(across, down) > SLOP_PX;
  }

  readonly pressed = (event: Event) => {
    const { clientX, clientY } = event as PointerEvent;
    this.press = { x: clientX, y: clientY };
    this.selected = false;
    this.clicked = false;
    this.openBeneath = Boolean(this.page.element.querySelector(OPEN_ABOVE));
  };

  // The head's main button: the day shown, from 9, or from the next full hour
  // when that day is today.
  add() {
    const calendar = this.calendar!;
    const day = dateValue(calendar.getDate());
    const now = instantToWall(Date.now());
    const start =
      day === dateValue(now)
        ? Math.min(
            now - (now % HOUR_MS) + HOUR_MS,
            wallFromCalendar(`${day}T23:00:00`),
          )
        : wallFromCalendar(`${day}T09:00:00`);
    this.open({
      startStr: calendarValue(start),
      endStr: calendarValue(start + HOUR_MS),
      allDay: false,
      view: calendar.view,
    } as DateSelectArg);
  }

  // Opens the page's form for a time: from a tap, a held drag or the head's
  // button. On a phone the head's button has the focus when the form closes,
  // if the form opened: a page not yet ready opens none.
  open(range: DateSelectArg) {
    if (!this.active) return this.select!(range);
    const form = this.page.formElement!();
    const opened = () =>
      form.addEventListener("hidden.bs.modal", this.focusAction, {
        once: true,
      });
    form.addEventListener("show.bs.modal", opened, { once: true });
    this.select!(range);
    form.removeEventListener("show.bs.modal", opened);
  }

  // without scrolling away from the time the finger was on
  readonly focusAction = () => {
    this.page.phoneHeadTarget
      .querySelector<HTMLElement>("[data-calendar-phone-action]")
      ?.focus({ preventScroll: true });
  };

  start(calendar: CalendarApi) {
    this.calendar = calendar;
    this.wide.headerToolbar = calendar.getOption("headerToolbar");
    this.wide.height = calendar.getOption("height");
    this.rememberWide();
    this.listen("addEventListener");
    this.awaitMidnight();
    if (this.active) this.layOut(true);
  }

  stop() {
    this.listen("removeEventListener");
    this.letClick();
    clearTimeout(this.timer);
    // a page Turbo keeps a copy of is drawn again from the start
    this.page.element.classList.remove("calendar-phone");
    this.calendar = undefined;
  }

  listen(how: "addEventListener" | "removeEventListener") {
    const calendar = this.page.calendarTarget;
    calendar[how]("pointerdown", this.pressed, true);
    calendar[how]("click", this.click, true);
    this.narrow[how]("change", this.fit);
    window[how]("beforeprint", this.paper);
    window[how]("afterprint", this.paper);
    window[how]("pageshow", this.newDay);
    document[how]("visibilitychange", this.newDay);
  }

  // The real time until Toronto's next midnight: a night the clocks change is
  // 23 or 25 hours long.
  awaitMidnight() {
    const next = startOfDay(instantToWall(Date.now())) + DAY_MS;
    this.timer = setTimeout(this.newDay, wallToInstant(next) - Date.now());
  }

  // A page left open past midnight: the head marks the new day and, where the
  // address names none, a phone goes to it.
  readonly newDay = () => {
    clearTimeout(this.timer);
    this.awaitMidnight();
    const drawn = this.page.phoneHeadTarget.dataset;
    if (drawn.calendarPhoneHeadTodayValue === today()) return;
    if (this.active && !addressDate()) this.moveTo(today());
    this.show(this.calendar!);
  };

  moveTo(day: string) {
    this.page.dayTurned?.();
    this.calendar!.gotoDate(day);
  }

  // What the page's own buttons may have changed on a wider window. An option
  // the page never set reads as nothing, and set as nothing would be off.
  rememberWide() {
    this.wide.weekends = this.calendar!.getOption("weekends") ?? true;
    this.wide.slotEventOverlap =
      this.calendar!.getOption("slotEventOverlap") ?? true;
  }

  readonly paper = (event: Event) => {
    this.printing = event.type === "beforeprint";
    // The window may have been turned meanwhile; the paper's own change of
    // width is past by the next frame.
    if (!this.printing) requestAnimationFrame(this.fit);
  };

  // The window crossed the border: the view changes and the day stays. Nothing
  // is written to the address, since nothing was chosen. Paper is often
  // narrower than 768px, and is no phone: what is on screen is printed.
  readonly fit = () => {
    if (!this.calendar || this.printing || this.active === this.laidOut) return;
    this.turning = true;
    if (this.active) this.narrowed();
    else this.widened();
    this.turning = false;
  };

  narrowed() {
    this.rememberWide();
    this.layOut(true);
    this.calendar!.changeView(
      openingView(true, this.wide.initialView, this.views)!,
      addressDate() ?? today(),
    );
  }

  // The view first: with weekends hidden again while one day is shown, a
  // Saturday would be left for the Monday after it.
  widened() {
    const calendar = this.calendar!;
    calendar.changeView(openingView(false, this.wide.initialView, this.views)!);
    this.layOut(false);
    // the range changed with the weekends, and FullCalendar asks no feed for that
    calendar.refetchEvents();
  }

  // The toolbar gives way to the head, but for what the page keeps of it. Every
  // day can be shown, and events lie side by side.
  layOut(phone: boolean) {
    const calendar = this.calendar!;
    const { headerToolbar, weekends, slotEventOverlap } = this.wide;
    this.laidOut = phone;
    this.page.element.classList.toggle("calendar-phone", phone);
    this.nameCalendar(phone);
    calendar.setOption(
      "headerToolbar",
      phone ? this.page.phoneToolbar() : headerToolbar,
    );
    calendar.setOption("weekends", phone || weekends);
    calendar.setOption("slotEventOverlap", !phone && slotEventOverlap);
    this.fitHeight(
      phone ? openingView(true, this.wide.initialView, this.views)! : "",
    );
  }

  // Without its toolbar FullCalendar gives the calendar no name: the month of
  // the head names it.
  nameCalendar(phone: boolean) {
    const calendar = this.page.calendarTarget;
    const month = this.page.phoneHeadTarget.querySelector<HTMLElement>(
      "[data-calendar-phone-head-target=month]",
    );
    if (!phone || !month) {
      calendar.removeAttribute("role");
      calendar.removeAttribute("aria-labelledby");
      return;
    }
    month.id ||= "calendar-phone-month";
    calendar.setAttribute("role", "region");
    calendar.setAttribute("aria-labelledby", month.id);
  }

  // The list is as long as what it lists.
  fitHeight(view: string) {
    this.calendar!.setOption(
      "height",
      view === PHONE_LIST ? "auto" : this.wide.height,
    );
  }

  choose({ view, date, weeks, today: toToday }: Choice) {
    const calendar = this.calendar!;
    const day = toToday ? today() : date;
    if (weeks) {
      calendar.incrementDate({ weeks });
      // a step by weeks picks no day, and gives up one still sought
      this.sought = undefined;
    }
    if (day) calendar.gotoDate(day);
    if (view) {
      this.fitHeight(view);
      calendar.changeView(view);
    }
    keepPlace(calendar.view, PHONE_DAY);
    this.show(calendar);
    if (!weeks) this.seek(day ?? dateValue(calendar.getDate()));
  }

  // In the list, the day picked comes to the top of the window, or else the
  // next one with something on it; once its feeds have answered.
  seek(date: string) {
    this.sought = date;
    this.bring();
  }

  readonly bring = () => {
    const sought = this.sought;
    if (sought === undefined || this.busy || !this.calendar) return;
    const headings =
      this.page.calendarTarget.querySelectorAll<HTMLElement>(".fc-list-day");
    [...headings]
      .find((heading) => heading.dataset.date! >= sought)
      ?.scrollIntoView({ block: "start" });
    this.sought = undefined;
  };

  // Tells the head what is shown.
  show(calendar: CalendarApi) {
    const head = this.page.phoneHeadTarget.dataset;
    head.calendarPhoneHeadTodayValue = today();
    head.calendarPhoneHeadViewValue = calendar.view.type;
    head.calendarPhoneHeadDayValue = dateValue(calendar.getDate());
  }
}

// The end of what a tap chooses: an hour on, or the day after a whole day.
export function oneHourOn(start: string, allDay: boolean) {
  const wall = wallFromCalendar(start);
  const end = wall + (allDay ? DAY_MS : HOUR_MS);
  return allDay ? dateValue(end) : calendarValue(end);
}
