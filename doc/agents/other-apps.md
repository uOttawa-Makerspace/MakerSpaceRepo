# Other apps that call this one

Read this before you change a route, a controller's JSON response, a serializer, an API error, authentication for JSON requests, or anything under `/api/v1`. Other front ends depend on these, and they ship separately: a change here can break them in production with every spec in this repository green.

## Who calls what

- **The staff app, MakerRepoApp** (React): https://github.com/uOttawa-Makerspace/MakerRepoApp. It uses `/api/v1` and some older JSON endpoints of the main site (sign-in, user lookups, the staff dashboard, card taps).
- **The Design Day site, design-day-react** (React): https://github.com/uOttawa-Makerspace/design-day-react. It reads the Design Day schedule, from `/api/v1` and from the Design Day admin area's data endpoint.
- **Card readers (tap boxes)** in each space post card taps to the RFID controller. Their software is a separate repository owned by another team. Do not change what readers send or receive, or the reader data this app keeps, without the maintainers' approval.

`config/initializers/cors.rb` and `config/routes/` show which areas each browser front end may call.

## Before you change a contract

1. Read the contract in `doc/api/v1/` (start with `doc/api/v1/README.md`). If your change alters a documented request, response, status or error code, it is a contract change.
2. For an endpoint outside `/api/v1`, search the request specs in `spec/requests/` for the path: specs named for the staff app or for JSON pin what it relies on.
3. Search the front end that calls it, as below, for the path and for every field you would rename, remove or retype.
4. A contract change needs the maintainers' approval and a matching change in the front end. Adding a field is usually safe; renaming, removing, retyping or changing a status is not.

## Inspecting another app

- Clone it shallow, into a scratch folder outside this checkout, for example:
  `git clone --depth 1 https://github.com/uOttawa-Makerspace/MakerRepoApp.git <scratch>/MakerRepoApp`
- Read only. Never commit, push, open issues or comment in that repository.
- Search for the endpoint path (for example `grep -rn "api/v1/users" src`), then read how the response is used: which fields, which statuses, which error codes.
- Delete the clone when you are done.

## Design Day code in this repository

The Design Day code here (`app/controllers/admin/design_days_controller.rb`, `app/controllers/api/v1/design_days_controller.rb`, `app/models/design_day.rb`, `app/models/design_day_schedule.rb`, `app/serializers/api/v1/design_day_serializer.rb`, `app/views/admin/design_days/` and `app/javascript/entrypoints/design_days.js`) may be changed like any other code. The data the Design Day site reads, from `/api/v1` and from the admin area's data endpoint, is a contract with that site: change it only together with design-day-react.
