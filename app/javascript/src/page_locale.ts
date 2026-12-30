import type { Config } from "datatables.net-bs5";
import { French } from "flatpickr/dist/esm/l10n/fr.js";
import type { CustomLocale } from "flatpickr/dist/types/locale";
import type { Options } from "flatpickr/dist/types/options";
import type TomSelect from "tom-select";

// The language of the page a widget is drawn on, and the widget texts the
// layout renders beside it on the <html> element (data-widget-texts, from
// config/locales/widgets-*.yml; see ApplicationHelper#request_text_attributes).
// The target is the widget's element, or the document for a widget started
// from a selector. A page without the texts keeps each library's own English.

// The texts of config/locales/widgets-*.yml.
interface WidgetTexts {
  datatables?: Config["language"];
  flatpickr?: Record<string, string>;
  tom_select?: TomSelectTexts;
}
interface TomSelectTexts {
  add: string;
  clear_all: string;
  no_results: string;
  remove: string;
}
// Tom Select's settings, with plugins only in the two forms titledPlugins reads,
// and the two keys the app's pickers set that Tom Select does not read.
export type PickerSettings = Omit<
  ConstructorParameters<typeof TomSelect>[1],
  "plugins"
> & {
  plugins?: string[] | Record<string, object>;
  searchOnKeyUp?: boolean;
  searchPlaceholder?: string;
};

function pageRoot(target: Element | Document) {
  // only a document has no ownerDocument
  return ((target.ownerDocument ?? target) as Document).documentElement;
}

export function pageLanguage(target: Element | Document) {
  return pageRoot(target).lang;
}

function widgetTexts(target: Element | Document): WidgetTexts {
  return JSON.parse(pageRoot(target).dataset.widgetTexts ?? "{}");
}

// DataTables options with its texts in the page's language; a language the
// options give (a search placeholder) is kept over them.
export function dataTableOptions(
  target: Element | Document,
  options: Config = {},
): Config {
  const language = widgetTexts(target).datatables;
  if (!language) return options;
  return { ...options, language: { ...language, ...options.language } };
}

// flatpickr's own French on a French page, with Sunday first like the site's
// calendars. `altFormat` names the format of the shown date (date or
// date_time), which the page's language words.
const FLATPICKR_LOCALES: Record<string, CustomLocale> = {
  fr: { ...French, firstDayOfWeek: 0 },
};

// A date and time picker on the 24-hour clock; flatpickrOptions copies these.
export const DATE_TIME = { enableTime: true, time_24hr: true, altInput: true };

export function flatpickrOptions(
  target: Element | Document,
  options: Options = {},
  altFormat: string | null = null,
): Options {
  const locale = FLATPICKR_LOCALES[pageLanguage(target)] ?? "default";
  const format = widgetTexts(target).flatpickr?.[altFormat as string];
  return { ...options, locale, ...(format && { altFormat: format }) };
}

// The plugins whose title the page words, and the data attribute of the select
// that may give its own (data-remove-title="Remove skill").
const PLUGIN_TITLES: Record<
  string,
  [attribute: string, key: keyof TomSelectTexts]
> = {
  remove_button: ["removeTitle", "remove"],
  clear_button: ["clearTitle", "clear_all"],
};

function pluginTitle(
  target: HTMLElement | Document,
  name: string,
  texts: TomSelectTexts,
) {
  const [attribute, key] = PLUGIN_TITLES[name] ?? [];
  if (!key) return {};
  // the document has no dataset
  return {
    title: (target as HTMLElement).dataset?.[attribute!] ?? texts[key],
  };
}

function titledPlugins(
  target: HTMLElement | Document,
  plugins: string[] | Record<string, object>,
  texts: TomSelectTexts,
) {
  const entries = Array.isArray(plugins)
    ? plugins.map((name): [string, object] => [name, {}])
    : Object.entries(plugins);
  return Object.fromEntries(
    entries.map(([name, settings]) => [
      name,
      { ...pluginTitle(target, name, texts), ...settings },
    ]),
  );
}

function textBlock(
  target: Element | Document,
  className: string,
  text: string,
) {
  const block = pageRoot(target).ownerDocument.createElement("div");
  block.className = className;
  block.textContent = text;
  return block;
}

function createOption(
  target: Element | Document,
  texts: TomSelectTexts,
  input: string,
) {
  const block = textBlock(target, "create", `${texts.add} `);
  const typed = block.ownerDocument.createElement("strong");
  typed.textContent = input;
  block.append(typed, "…");
  return block;
}

// Tom Select options with its texts (no results, add, remove, clear) in the
// page's language; a render function or plugin title the options give is kept.
export function tomSelectOptions(
  target: HTMLElement | Document,
  options: PickerSettings = {},
): PickerSettings {
  const texts = widgetTexts(target).tom_select;
  if (!texts) return options;
  return {
    ...options,
    render: {
      no_results: () => textBlock(target, "no-results", texts.no_results),
      option_create: (data: { input: string }) =>
        createOption(target, texts, data.input),
      ...options.render,
    },
    plugins: titledPlugins(target, options.plugins ?? [], texts),
  };
}
