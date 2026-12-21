# Design Day admin views

These templates are the admin page where the maintainers set each year's Design Day: its dates, its schedule and the data the Design Day site reads.

- The Design Day site (https://github.com/uOttawa-Makerspace/design-day-react) consumes the data saved here, through `app/controllers/admin/design_days_controller.rb` and `app/controllers/api/v1/design_days_controller.rb`. Keep the data it reads in the same shape, or change design-day-react in step.
- Before a change, read `doc/agents/other-apps.md` and `doc/api/v1/design_day.md`.
