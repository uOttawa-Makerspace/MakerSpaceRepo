import { Controller } from "@hotwired/stimulus";
import type TomSelect from "tom-select";

// A select with the picker the tom-select controller builds on it.
type PickerSelect = HTMLSelectElement & TomSelect["input"];

// What /printers/last_user_assigned_to_printer answers under each printer id.
interface LastUser {
  id: number;
  username: string;
  name: string;
}

// The print failed form of the printer usage log. A Notify failed button fills
// it with its row's printer and the user of that printer's last session, in use
// or not. Picking a printer while no user is picked fills in the same user.
export default class extends Controller {
  static targets = ["user", "printer", "notes"];

  declare readonly userTarget: PickerSelect;
  declare readonly printerTarget: PickerSelect;
  declare readonly notesTarget: HTMLInputElement;
  declare lastUsers: Partial<Record<string, LastUser>>;

  connect() {
    this.lastUsers = {};
    fetch("/printers/last_user_assigned_to_printer", {
      headers: { Accept: "application/json" },
    })
      .then((response) => {
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        return response.json();
      })
      .then((json) => (this.lastUsers = json))
      .catch((error) =>
        console.error("Could not load the last user of each printer", error),
      );
  }

  // A Notify failed button: its row's last user and printer, and empty notes.
  // The user is left empty when the printer's last session has no user. The
  // button's data attributes are read as text.
  fill(event: Event & { currentTarget: HTMLElement }) {
    const { username, printerNumber } = event.currentTarget.dataset;
    const { userTarget, printerTarget, notesTarget } = this;
    const users = userTarget.tomselect!;
    users.clearOptions();
    users.clear(true);
    if (username) {
      users.addOption({ id: username, name: username });
      users.setValue(username);
    }
    // Silent, so picking the printer does not fill in its last user.
    printerTarget.tomselect!.setValue(printerNumber!, true);
    notesTarget.value = "";
  }

  // The user of the picked printer's last session, unless a user is picked.
  fillLastUser() {
    const { userTarget, printerTarget } = this;
    const users = userTarget.tomselect!;
    const last = this.lastUsers[printerTarget.value];
    if (users.getValue() || !last?.username) return;
    users.addOption({ id: last.username, name: last.name });
    users.refreshOptions();
    users.setValue(last.username);
  }
}
