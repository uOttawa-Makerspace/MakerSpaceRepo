// The feed of a calendar page under test: its requests are held until the
// example answers them, in any order.
import { vi } from "vitest";

export function holdRequests() {
  const answers = [];
  vi.stubGlobal(
    "fetch",
    vi.fn(() => new Promise((resolve) => answers.push(resolve))),
  );
  return answers;
}

export const answer = (body, { status = 200, headers = {} } = {}) =>
  new Response(JSON.stringify(body), { status, headers });

// Asks the calendar's source for a week, as FullCalendar does: the source's
// own success and failure hooks are told the outcome, which settles with it.
export const askWeek = (calendar, week = "2027-03-14") =>
  new Promise((resolve) => {
    const source = calendar.options.events;
    source.events(
      { startStr: week, endStr: `${week}+7` },
      (rows) => {
        source.success?.(rows);
        resolve({ rows });
      },
      (error) => {
        source.failure(error);
        resolve({ error });
      },
    );
  });

// Lets the answers given be read.
export const delivered = () => new Promise((resolve) => setTimeout(resolve, 0));
