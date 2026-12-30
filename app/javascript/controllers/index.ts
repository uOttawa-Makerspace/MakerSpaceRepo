import { Application } from "@hotwired/stimulus";
import { registerControllers } from "stimulus-vite-helpers";
import { registerOnDemand } from "../src/on_demand_controllers.js";

// Every *_controller.js or .ts file in this folder and its subfolders is a Stimulus
// controller. The calendar and data table controllers bring FullCalendar and
// DataTables, the largest libraries of the site, which few pages use: they are
// downloaded and registered only when a page names them. The rest is part of
// the application script that every page loads. (Vite needs the globs written
// out, so the on-demand list appears twice.)
const application = Application.start();
registerControllers(
  application,
  import.meta.glob(
    [
      "./**/*_controller.{js,ts}",
      "!./**/*calendar_controller.{js,ts}",
      "!./datatable_controller.{js,ts}",
    ],
    { eager: true },
  ),
);
registerOnDemand(
  application,
  import.meta.glob([
    "./**/*calendar_controller.{js,ts}",
    "./datatable_controller.{js,ts}",
  ]),
);
