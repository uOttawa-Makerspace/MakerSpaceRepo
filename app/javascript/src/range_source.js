// The rows of a feed for the calendar's range (?start&end): `rowsOf` is given
// the body and the response.
async function fetchRange(url, info, rowsOf) {
  const range = new URLSearchParams({ start: info.startStr, end: info.endStr });
  const response = await fetch(`${url}?${range}`, {
    headers: { Accept: "application/json" },
  });
  if (!response.ok) throw new Error(`${url} answered ${response.status}`);
  return rowsOf(await response.json(), response);
}

// Whether the rows held for one range have all of another. The calendar writes
// every date the same way, so they compare as text.
const covers = (held, asked) =>
  held && held.startStr <= asked.startStr && asked.endStr <= held.endStr;

// A calendar source that asks the feed once per range and draws the rows
// `visible` makes of them, so a filter checkbox redraws without asking again,
// and so does a week of the month it holds. `visible` is given the rows held,
// which may run past the range asked for, and that range. `rowsOf` may give the
// rows in an object, beside what else the body says (whose calendar could not
// be read), which `visible` then takes apart at each draw. A failed request is
// forgotten, so the next redraw asks again; `forget` drops the rows too, for
// when the feed has changed.
export function rangeSource(id, url, rowsOf, visible) {
  let fetched = { range: null, rows: Promise.resolve([]) };
  return {
    id,
    forget: () => (fetched.range = null),
    events: (info, success, failure) => {
      if (!covers(fetched.range, info)) {
        const asked = { range: info, rows: fetchRange(url, info, rowsOf) };
        asked.rows.catch(() => (asked.range = null));
        fetched = asked;
      }
      // An answer for a range no longer asked for says nothing: the calendar
      // drops it, and a failure of it would be told as one of the range shown.
      const asked = fetched;
      const ifAsked = (tell) => (result) => asked === fetched && tell(result);
      asked.rows
        .then(ifAsked((rows) => visible(rows, info)))
        .then(ifAsked(success), ifAsked(failure));
    },
  };
}

// The values of the unticked boxes.
export const unticked = (boxes) =>
  new Set(boxes.filter((box) => !box.checked).map((box) => box.value));
