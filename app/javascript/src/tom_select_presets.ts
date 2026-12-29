import type TomSelect from "tom-select";
import { reportFailure, requestJson } from "./request_error";
import { remoteUserSearch } from "./remote_user_search";

// A user as the server's user searches answer it. All send the username. The two
// that answer by viewer (User.picker_fields) send the name to staff only, and
// /users/search never sends the id.
interface ViewedUser {
  username: string;
  name?: string;
}
interface FullUser {
  id: number;
  username: string;
  name: string;
}
// What each search sends for a user.
interface Searches {
  "/users/search": ViewedUser;
  "/repositories/populate_users": ViewedUser & { id: number };
  "/project_kits/populate_kit_users": FullUser;
  "/volunteers/populate_users": FullUser;
}
// A user offered or picked, whose id is the username.
interface UserItem {
  id: string;
  name?: string;
}
type Escape = (text: unknown) => string;

// The picker settings shared by several selects or needing code, by the name a
// select gives in data-tom-select-preset-value (see the tom-select controller).
// Each preset returns a fresh set for its select: TomSelect keeps the object it
// is given.

// A server search: from `minLength` typed characters, asks `path` for the users
// matching the text (as the `search` query parameter) and offers each user the
// mapper makes. A failed or non-JSON answer shows an error toast and answers the
// list with no options, so the picker never keeps waiting. With `clearFirst`,
// the results of the last search are dropped before the new ones are shown.
function remoteSearch<Path extends keyof Searches>(
  path: Path,
  mapper: (user: Searches[Path]) => object,
  minLength: number,
  { clearFirst = false } = {},
) {
  return remoteUserSearch({
    minLength,
    request: (query: string) =>
      requestJson<{ users: Searches[Path][] }>(
        `${path}?${new URLSearchParams({ search: query })}`,
        undefined,
        {
          requireBody: true,
        },
      ),
    offer(data, query, picker) {
      if (clearFirst) picker.clearOptions();
      return data.users.map(mapper);
    },
    onError: reportFailure,
  });
}

// A link to the user's profile that opens in a new tab without opening the
// picker's list. The texts are set as text, so they need no escaping.
function profileLink(className: string, text: string, username: string) {
  const link = document.createElement("a");
  link.className = className;
  link.innerText = text;
  link.href = `/${username}`;
  link.setAttribute("target", "_blank");
  link.addEventListener("click", (evt) => evt.stopPropagation());
  return link;
}

// The name a picked or offered user is shown by: their username when they have
// no name.
function shownName(item: UserItem) {
  return item.name || item.id;
}

function userSearchItem(item: UserItem) {
  return profileLink("ts-item", shownName(item), item.id);
}

function userSearchOption(item: UserItem) {
  const div = document.createElement("div");
  div.className = "ts-option";
  const strong = document.createElement("strong");
  strong.innerText = shownName(item);
  div.append(strong, profileLink("ms-2", `@${item.id}`, item.id));
  return div;
}

// The users a server search answers, as the options of a picker that submits
// the username or the id.
// The username is kept beside the name so a user can be found by either.
const byUsername = (user: ViewedUser) => ({
  id: user.username,
  name: user.name,
  username: user.username,
});
const byId = (user: FullUser) => ({
  id: user.id,
  name: user.name,
  username: user.username,
});

// The user search of the staff dashboard, the print failed form and the
// repository page: users by username, from the second character.
function userSearch(el: HTMLSelectElement) {
  return {
    // https://github.com/orchidjs/tom-select/issues/78#issuecomment-837319408
    // Disable local search
    searchField: [],
    valueField: "id",
    labelField: "name",
    options: [],
    plugins: el.multiple ? ["remove_button"] : [],
    searchPlaceholder: "Choose User...",
    searchOnKeyUp: true,
    ...remoteSearch("/users/search", byUsername, 2, { clearFirst: true }),
    render: { item: userSearchItem, option: userSearchOption },
  };
}

// The new staff picker of the admin add new staff page: several users, sent
// by username, from the second character.
function newStaff() {
  return {
    valueField: "id", // what gets submitted to Rails
    labelField: "name", // what gets displayed
    searchField: ["name", "username"],
    options: [],
    maxItems: null,
    hideSelected: true,
    plugins: ["remove_button"],
    closeAfterSelect: false,
    ...remoteSearch("/repositories/populate_users", byUsername, 2),
    render: {
      item: (item: UserItem, escape: Escape) => `<div class="ts-item">
          <a class="ms-1" href="/${escape(item.id)}">${escape(item.name)}</a>
        </div>`,
      option: (item: UserItem, escape: Escape) => `<div class="ts-option">
          <strong>${escape(item.name)}</strong>
          <small class="text-muted ms-2">@${escape(item.id)}</small>
        </div>`,
    },
  };
}

// The user picker of the new project kit form, from the second character.
function kitUser() {
  return {
    searchField: ["name", "username"],
    valueField: "id",
    labelField: "name",
    options: [],
    maxOptions: 10,
    searchOnKeyUp: true,
    ...remoteSearch("/project_kits/populate_kit_users", byId, 2),
  };
}

// The captain and member search of the admin team pages, from the second
// character.
function teamCaptain() {
  return {
    searchField: ["username"],
    valueField: "id",
    labelField: "username",
    maxOptions: 10,
    searchPlaceholder: "Add Team Captain...",
    searchOnKeyUp: true,
    ...remoteSearch(
      "/repositories/populate_users",
      (user) => ({
        id: user.id,
        username: `${user.name} (${user.username})`,
      }),
      2,
    ),
  };
}

// A list searched by name, with all of its options shown.
function nameSelect() {
  return {
    searchField: ["name"],
    valueField: "id",
    labelField: "name",
    maxOptions: null,
    searchOnKeyUp: true,
  };
}

// A single pick that can also be typed as a new value, with remove, restore
// on backspace and clear buttons.
function tags() {
  return {
    plugins: ["remove_button", "restore_on_backspace", "clear_button"],
    create: true,
    persist: false,
  };
}

// The new owner and add member search of the repository form and page: users
// by username, from the second character.
function repositoryUser() {
  return {
    searchField: ["username"],
    valueField: "id",
    labelField: "username",
    maxOptions: 10,
    searchPlaceholder: "Add Owner...",
    searchOnKeyUp: true,
    ...remoteSearch(
      "/repositories/populate_users",
      ({ id, username }) => ({ id, username }),
      2,
    ),
  };
}

// The user picker of the new volunteer event form, from the second character.
function volunteerUser() {
  return {
    searchField: ["name", "username"],
    valueField: "id",
    labelField: "name",
    options: [],
    maxOptions: 10,
    searchPlaceholder: "Choose User...",
    searchOnKeyUp: true,
    ...remoteSearch("/volunteers/populate_users", byId, 2),
  };
}

// A project proposal's semester, blank when it has none.
function proposalSemester(data: { semester?: string }, escape: Escape) {
  return `<small class="text-muted">${escape(data.semester || "")}</small>`;
}

interface Proposal {
  text: string;
  semester?: string;
}

// A project proposal with its semester under its title.
function projectProposal() {
  return {
    render: {
      option: (data: Proposal, escape: Escape) => `<div>
            <span>${escape(data.text)}</span>
            <br />
            ${proposalSemester(data, escape)}
            </div>`,
      item: (data: Proposal, escape: Escape) => `<span>
            ${escape(data.text)}
            <br />
            ${proposalSemester(data, escape)}
            </span>`,
    },
  };
}

function lockerText(
  data: { text: string; size: string; staffOnly?: string },
  escape: Escape,
) {
  const staffOnly = data.staffOnly == "true" ? " - Staff only" : "";
  return `<div>Locker ${escape(data.text)} - Size ${escape(data.size)}${staffOnly}</div>`;
}

// The preferred locker of the locker request form, with its size.
function preferredLocker() {
  return { render: { option: lockerText, item: lockerText } };
}

// A summary of a locker size and its product variant (the option's data-data).
function variantOption(data: { text: string; data?: string }, escape: Escape) {
  const variant = (data.data && JSON.parse(data.data)) || {};
  return `<div>
                    <span>${escape(data.text)}</span> <br />
                    <span><b>Display Name:</b> ${escape(variant.displayName || "")}</span> <br />
                    <span><b>SKU:</b> <code>${escape(variant.sku || "")}</code></span> <br />
                    <span><b>Price:</b> <code>${escape(variant.price || "")}</code></span>
                  </div>`;
}

// A locker size select of the locker inventory, showing each size's variant.
function lockerVariant() {
  return { render: { option: variantOption } };
}

const PRESETS: Record<string, (el: HTMLSelectElement) => object> = {
  "repository-user": repositoryUser,
  "volunteer-user": volunteerUser,
  "project-proposal": projectProposal,
  "preferred-locker": preferredLocker,
  "locker-variant": lockerVariant,
  "user-search": userSearch,
  "new-staff": newStaff,
  "kit-user": kitUser,
  "team-captain": teamCaptain,
  "name-select": nameSelect,
  tags,
};

// The preset's settings for the select; none when the select names no preset.
export function tomSelectPreset(
  name: string | null | undefined,
  el: Element,
): object {
  if (!name) return {};
  if (!Object.hasOwn(PRESETS, name))
    throw new Error(`Unknown tom-select preset "${name}"`);
  return PRESETS[name](el as HTMLSelectElement);
}
