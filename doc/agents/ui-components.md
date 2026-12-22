# Shared view components

Read this before you write markup that another page already has, or change a component in `app/components/`.

- **Look for a component first.** Read the folder; each class starts with a comment that says what it draws and what its arguments mean. `AlertComponent` (coloured message boxes) and `TableComponent` (data tables that fit a phone) are the general ones. `AdminChangeHistoryComponent` shows how a feature component is built from a general one.
- **A component is general once three real places use it.** Before that, keep the markup where it is, or keep the component specific to its feature. A general component knows nothing about any page.
- **Options say what is meant**, from a fixed list, and an unknown value raises. No `class:` argument and no free strings that end up as classes. Add an option only for a difference a real page needs today.
- **Every component gets a spec for each option** (and one that an unknown value raises), in `spec/components/`. A behaviour in the browser gets a system spec.
- **Every general component gets a counter** in `spec/config/style_ratchet_spec.rb`, so the hand-written form of the same thing can only become rarer.
- **Visible changes come with screenshots**, before and after, on a phone (390px) and a desktop (1280px), and the maintainers' approval before the merge.
