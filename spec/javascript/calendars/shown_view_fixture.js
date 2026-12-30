// The view FullCalendar hands datesSet, for a range that holds today.
export const shownView = (type) => ({
  type,
  calendar: { getDate: () => new Date() },
  currentStart: new Date(),
  currentEnd: new Date(Date.now() + 1),
});
