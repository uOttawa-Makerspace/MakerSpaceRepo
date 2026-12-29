import { stripTypeScriptTypes } from "node:module";
import js from "@eslint/js";
import globals from "globals";

// Names that are defined outside the module that uses them: set on window by
// another script, provided by a library's own script tag, or defined by an
// inline script in a view.
const pageGlobals = {
  debounce: "readonly",
  Turbo: "readonly",
  Chartkick: "readonly",
  YT: "readonly",
  issueSummary: "readonly",
  check_proficient_project: "readonly",
  check_learning_module: "readonly",
  // the flatpickr module sets window.flatpickr when it is imported
  flatpickr: "readonly",
};

// ESLint's own parser reads JavaScript only. The types of a .ts file are
// blanked out with Node's own stripper first: every other character keeps its
// line and column, so each report points at the right place. Types are checked
// by bin/js-typecheck. A type that is imported must be imported with
// `import type` (tsconfig.json: verbatimModuleSyntax), or it is reported here
// as unused.
function blankTypes(source) {
  let code;
  try {
    code = stripTypeScriptTypes(source);
  } catch (error) {
    // the stack of a syntax error starts with ":<line>"
    error.lineNumber = Number(/^:(\d+)/.exec(error.stack)?.[1] ?? 1);
    throw error;
  }
  // a letter outside ASCII in a type is blanked with an unusual space, which
  // no-irregular-whitespace would report: make it an ordinary one
  return code.replace(/[^\0-\x7f]/g, (char, at) =>
    char === source[at] ? char : " ",
  );
}

const typesBlanked = {
  meta: { name: "types-blanked", version: "1" },
  preprocess: (source) => [blankTypes(source)],
  postprocess: (messages) => messages.flat(),
};

export default [
  {
    // .worktrees and doc hold local-only checkouts and tooling (with their own node_modules)
    ignores: [
      "public/**",
      "node_modules/**",
      "tmp/**",
      "coverage/**",
      ".worktrees/**",
      "doc/**",
      "vendor/**",
    ],
  },
  {
    files: ["app/javascript/**/*.{js,ts}"],
    ...js.configs.recommended,
    languageOptions: {
      ecmaVersion: "latest",
      sourceType: "module",
      globals: { ...globals.browser, ...pageGlobals },
    },
    rules: {
      ...js.configs.recommended.rules,
      complexity: ["error", 7],
      "max-depth": ["error", 4],
    },
  },
  {
    files: ["app/javascript/**/*.ts"],
    processor: typesBlanked,
    rules: {
      // Prettier writes every semicolon. Blanking type arguments that span
      // lines leaves a newline before the "(", which this rule would report.
      "no-unexpected-multiline": "off",
      // A field with no value must be written with `declare`. Without it the
      // class makes a field of its own, set to undefined, which hides the
      // accessor Stimulus defines for a target or a value.
      "no-restricted-syntax": [
        "error",
        {
          selector:
            "PropertyDefinition:not([value])[key.type!='PrivateIdentifier']",
          message: "Write `declare` before a field with no value.",
        },
      ],
    },
  },
  {
    files: ["spec/javascript/**/*.js"],
    ...js.configs.recommended,
    languageOptions: {
      ecmaVersion: "latest",
      sourceType: "module",
      globals: { ...globals.browser, ...globals.node, ...pageGlobals },
    },
    rules: { ...js.configs.recommended.rules },
  },
];
