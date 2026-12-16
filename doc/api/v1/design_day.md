# Design Day API

Public configuration for the Design Day app. Replaces `GET /admin/design_day/data` (which stays for now). Role: P (no token; any `Authorization` header is ignored).

## GET /api/v1/design_day

200:

```json
{
  "year": 2026,
  "semester": "winter",
  "day": "2026-03-14",
  "sheet_key": "1AbC...",
  "show_floorplans": true,
  "show_floorplans_day2": true,
  "floorplan_urls": ["https://.../floorplan.png"],
  "floorplan_titles": ["Level 1"],
  "floorplan_days": [1],
  "floorplan_preview_urls": [
    "https://.../rails/active_storage/representations/proxy/.../floorplan.png"
  ]
}
```

- Design day spans two days. `show_floorplans` is the day 1 switch, `show_floorplans_day2` the day 2 switch. `floorplan_days[i]` (`1` or `2`) is the day of `floorplan_urls[i]`; floorplans uploaded before days existed are day `1`. Both fields were added additively.

- `floorplan_preview_urls[i]` is a downsized copy of `floorplan_urls[i]` (WebP, at most 1600 pixels on its longer side) for tiles and thumbnails; the lightbox keeps `floorplan_urls`. Unlike `floorplan_urls` (storage links valid a few minutes), preview URLs do not expire and are served with a public cache header, so browsers and the CDN can keep them. A floorplan that is not a PNG, JPEG, GIF or WebP is its own preview (a proxy URL to the file). The previews are made when an admin saves the Design Day form; a preview not made yet is made on its first request. Added additively.

- The four floorplan lists are parallel (index `i` is the same floorplan in each) and in upload order, oldest first, here and in the legacy endpoint.

- Exactly these keys. Not sent (the app never read them): `id`, `is_live`, timestamps.
- `schedules` was removed: the student and judge schedules now live in the Google Sheet (`sheet_key`) and the Design Day app reads them from there. This is a deliberate exception to the additive-only rule; the Design Day app, the only client, stopped reading `schedules` before the field was dropped. The legacy endpoint still sends `design_day_schedules`.
- Differences from the legacy payload: no schedules, and `floorplan_urls` / `floorplan_titles` are always arrays (legacy: `null` when no floorplan). `floorplan_titles[i]` may be `null`.
- `semester` is `winter` (Jan-Apr), `summer` (May-Aug) or `fall` (Sep-Dec).
- With no design day configured the answer is a placeholder (today, empty `sheet_key`, `show_floorplans: false`, empty arrays); nothing is written (the legacy endpoint creates a row).
- Cached by nobody: `Cache-Control: no-store`.

## GET /api/v1/design_day/sheet

A cached copy of the Design Day sheet's tabs (the sheet named by `sheet_key`), so the Design Day app does not call the Google Sheets API from every visitor's browser. Role: P (no token), like `GET /api/v1/design_day`. Added additively.

200:

```json
{
  "fetched_at": "2026-03-14T09:00:00-04:00",
  "tabs": {
    "DD1": [["Category", "Description", "Location"], ["..."]],
    "Other DD1": [["Role", "FR", "EN"], ["..."]],
    "DD2": [["..."]],
    "Other DD2": [["..."]]
  }
}
```

- `tabs` holds the tabs `DD1`, `Other DD1`, `DD2` and `Other DD2`, each as the rows Google's `values` API answers for the whole tab (rows of strings, trailing empty cells left out, as with `values:batchGet`). A tab the sheet does not have is left out of `tabs`. `fetched_at` is when the copy was read from Google.
- The copy is read from Google at most once a minute for all visitors. When Google cannot be read the previous copy is answered, so `fetched_at` can be older than a minute.
- Errors (the usual `{error: {code, message, reference}}`): `404 not_found` when the design day has no sheet id; `503 sheet_unavailable` when there is no copy yet and Google cannot be read right now, or the server has no Google API key; `429 rate_limited` past 600 requests a minute from one address. On any of these the app reads the sheet from Google itself.
- `Cache-Control: no-store`, like every `/api/v1` answer.

## CORS

Only the Design Day origins may read these paths (`/api/v1/design_day` and `/api/v1/design_day/sheet`) from a browser: `https://designday.makerepo.com` and `https://<preview>.design-day-react.pages.dev` (anchored). Methods `GET`, `OPTIONS`; header `Content-Type`; no credentials. Every other origin (including the staff app, `localhost` and GitHub Pages) gets no `Access-Control-Allow-*` headers for this path. Non-browser clients are unaffected.
