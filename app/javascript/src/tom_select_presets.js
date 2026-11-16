import { reportFailure, requestJson } from "./request_error";

// The picker settings that need code, by the name a select gives in
// data-tom-select-preset-value (see the tom-select controller). Each preset
// returns a fresh set for its select: TomSelect keeps the object it is given.

// A link to the user's profile that opens in a new tab without opening the
// picker's list.
function profileLink(className, text, username) {
  const link = document.createElement("a");
  link.className = className;
  link.innerText = text;
  link.href = `/${username}`;
  link.setAttribute("target", "_blank");
  link.addEventListener("click", (evt) => evt.stopPropagation());
  return link;
}

function userSearchItem(item, escape) {
  const name = item.name ? escape(item.name) : escape(item.id);
  return profileLink("ts-item", name, escape(item.id));
}

function userSearchOption(item, escape) {
  const div = document.createElement("div");
  div.className = "ts-option";
  const strong = document.createElement("strong");
  strong.innerText = item.name ? escape(item.name) : escape(item.id);
  div.append(strong);
  div.append(profileLink("ms-2", `@${escape(item.id)}`, escape(item.id)));
  return div;
}

// The user search of the staff dashboard, the print failed form and the
// repository page: the server's users matching the typed text, by username.
function userSearch(el) {
  return {
    // https://github.com/orchidjs/tom-select/issues/78#issuecomment-837319408
    // Disable local search
    searchField: [],
    // Sends user ID
    valueField: "id",
    labelField: "name",
    options: [],
    plugins: el.multiple ? ["remove_button"] : [],
    searchPlaceholder: "Choose User...",
    searchOnKeyUp: true,
    load: function (type, callback) {
      if (type.length < 2) {
        return callback();
      }

      let url = "/users/search?search=" + type;
      fetch(url)
        .then((response) => response.json())
        .then((data) => {
          // Clear leftover search results
          this.clearOptions();
          callback(
            data.users.map((user) => {
              return { id: user.username, name: user.name };
            }),
          );
        })
        .catch(() => {
          callback();
        });
    },
    shouldLoad: function (type) {
      return type.length > 2;
    },
    render: { item: userSearchItem, option: userSearchOption },
  };
}

// The new staff picker of the admin add new staff page: several users, sent
// by username.
function newStaff() {
  return {
    valueField: "id", // what gets submitted to Rails
    labelField: "name", // what gets displayed
    searchField: "name",
    options: [],
    maxItems: null, // or a number if you want to limit selections
    hideSelected: true,
    plugins: ["remove_button"], // adds the "x" to remove items
    closeAfterSelect: false,

    load(query, callback) {
      if (query.length < 2) return callback();
      requestJson(
        `/repositories/populate_users?search=${encodeURIComponent(query)}`,
        undefined,
        { requireBody: true },
      )
        .then((data) =>
          callback(
            data.users.map((u) => ({
              id: u.username, // this is what will be submitted
              name: u.name,
            })),
          ),
        )
        .catch((error) => {
          reportFailure(error);
          callback();
        });
    },
    shouldLoad: (query) => query.length >= 2,

    render: {
      item: (item, escape) => {
        return `<div class="ts-item">
          <a class="ms-1" href="/${escape(item.id)}">${escape(item.name)}</a>
        </div>`;
      },
      option: (item, escape) => {
        return `<div class="ts-option">
          <strong>${escape(item.name)}</strong>
          <small class="text-muted ms-2">@${escape(item.id)}</small>
        </div>`;
      },
    },
  };
}

// The user picker of the new project kit form.
function kitUser() {
  return {
    searchField: ["name"],
    valueField: "id",
    labelField: "name",
    options: [],
    maxOptions: 5,
    searchOnKeyUp: true,
    load: function (type, callback) {
      let url = "/project_kits/populate_kit_users?search=" + type;
      fetch(url)
        .then((response) => response.json())
        .then((data) => {
          callback(
            data.users.map((user) => {
              return { id: user.id, name: user.name };
            }),
          );
        });
    },
    shouldLoad: function (type) {
      return type.length > 2;
    },
  };
}

// The captain and member search of the admin team pages.
function teamCaptain() {
  return {
    searchField: ["username"],
    valueField: "id",
    labelField: "username",
    maxOptions: 5,
    searchPlaceholder: "Add Team Captain...",
    searchOnKeyUp: true,
    load: function (type, callback) {
      let url = "/repositories/populate_users?search=" + type;
      fetch(url)
        .then((response) => response.json())
        .then((data) => {
          callback(
            data.users.map((user) => {
              return {
                id: user.id,
                username: user.name + " (" + user.username + ")",
              };
            }),
          );
        });
    },
    shouldLoad: function (type) {
      return type.length > 2;
    },
  };
}

const PRESETS = {
  "user-search": userSearch,
  "new-staff": newStaff,
  "kit-user": kitUser,
  "team-captain": teamCaptain,
};

// The preset's settings for the select; none when the select names no preset.
export function tomSelectPreset(name, el) {
  if (!name) return {};
  return PRESETS[name](el);
}
