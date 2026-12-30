# Shared view components

Read this before you write markup that another page already has, or change a component in `app/components/`.

- **Look for a component first.** Read the folder; each class starts with a comment that says what it draws and what its arguments mean. `AlertComponent` (coloured message boxes), `BadgeComponent` (short labels for a state or a count), `IconCircleComponent` (a round spot with an icon), `StatCardComponent` (one number with what it counts and an icon), `TableComponent` (data tables that fit a phone), `SortableHeaderComponent` (a column header that sorts its table), `SwitchComponent` (a switch that sends its state at once) and `NavMenuComponent` (a menu of the header bars) are the general ones. `AdminChangeHistoryComponent` shows how a feature component is built from a general one.
- **A component is general once three real places use it.** Before that, keep the markup where it is, or keep the component specific to its feature. A general component knows nothing about any page.
- **A component's styles and Stimulus controller** are in `app/javascript/stylesheets/` and `app/javascript/controllers/` today, and may be named for the behaviour (`app/javascript/stylesheets/table_scroll.scss`, `app/javascript/controllers/table_scroll_controller.ts`).
- **Options say what is meant**, from a fixed list, and an unknown value raises. Colour, border, padding and text size are named options, never classes. Add one only for a difference a real page needs today.
- **Every component gets a spec for each option** (and one that an unknown value raises), in `spec/components/`. A behaviour in the browser gets a system spec.
- **Every general component gets a counter** in `spec/config/style_ratchet_spec.rb`, so the hand-written form of the same thing can only become rarer.
- **Not every table has to move at once.** The sub-spaces table on the page that edits a space is still written by hand: its `table-responsive` box already scrolls it on a phone.
- **Visible changes come with screenshots**, before and after, on a phone (390px) and a desktop (1280px), and the maintainers' approval before the merge.

## Adjusting a component from a page

The general components inherit `ApplicationComponent` (`app/components/application_component.rb`), so a page adjusts one like a plain tag. A new one does the same: it takes `**attributes`, hands them to `super` and builds its outermost element with `html_attributes`.

```erb
<%= render BadgeComponent.new(@count, kind: :warning, class: "ms-1", data: { list_target: "count" }) %>
<%= render BadgeComponent.new(user.name, kind: :info, href: user_path(user)) %>
```

- **A page may pass** `id`, `title`, `role`, `data`, `aria`, `tabindex`, `target`, `rel` and `class`. `class` takes what `class_names` takes, such as `{ "d-none" => hidden }`.
- **`class` is for layout only:** margins, display, flex and grid placement, position, float, width, height and `text-truncate`. The exact list is `ApplicationComponent::LAYOUT_CLASS`.
- **Any other argument or class raises** an `ArgumentError`. A script or a spec finds an element by `data:`, not by a class.
- **The component's own values win** over the page's for the same `data` or `aria` key. A page's `data` `controller` and `action` are added to the component's.
- **With a wrapper**, the page's attributes and classes go on the outermost element. `TableComponent` puts `id:` on the table, where scripts look for it, and refuses `role`, `tabindex` and an aria label, which its script writes itself.
- **`title` is the tooltip.** A visible heading is an option of its own, or a slot.
- **`href:` makes a badge a link.** Its class comment says which addresses are linked.

## Adding a kind or a look

Add an entry to the component's list (`KINDS` or `LAYOUTS` for an alert, `LOOKS` for a badge), say in the class comment what it means, and write its classes out in the component's spec. A badge kind goes under both `:solid` and `:soft`. An unknown value raises a `KeyError` that names the values the component knows.
