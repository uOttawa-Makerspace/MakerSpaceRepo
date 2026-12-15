// Stylelint catches CSS mistakes (unknown properties and units, invalid hex
// colours, duplicate properties and selectors, empty blocks, broken grid area
// names). It does not enforce style or ordering, and it does not count hex
// colours or !important: spec/config/style_ratchet_spec.rb does that.
//
// The rules are written out here instead of extending a shared config. The
// stylelint-scss plugin supplies the Sass-aware versions of the rules that
// cannot read Sass syntax (at-rules, functions, property values) and a few
// Sass-only checks.
//
// Cases that existed when a rule was turned on are recorded in
// stylelint-suppressions.json, so only new cases fail; doc/maintenance.md
// ("Stylesheet lint") has the workflow. Fixing a recorded case can change how
// pages look, so each fix shows the compiled CSS changes nothing, or comes
// with before and after screenshots.
//
// no-invalid-position-at-import-rule stays off until the stylesheets move
// from Sass @import to @use: Sass allows @import after rules (64 of them
// today), and @use must come first, so the rule only fits after that move.

export default {
  customSyntax: "postcss-scss",
  plugins: ["stylelint-scss"],
  rules: {
    // !default and !global are Sass variable flags
    "annotation-no-unknown": [
      true,
      { ignoreAnnotations: ["default", "global"] },
    ],
    "at-rule-descriptor-no-unknown": true,
    "at-rule-descriptor-value-no-unknown": true,
    "at-rule-no-deprecated": true,
    // The core rule cannot read Sass's own at-rules, such as @function's
    // signature, so it checks the CSS at-rules only.
    "at-rule-prelude-no-invalid": [
      true,
      {
        ignoreAtRules: [
          "media",
          "function",
          "mixin",
          "include",
          "if",
          "else",
          "each",
          "return",
          "use",
          "forward",
        ],
      },
    ],
    "block-no-empty": true,
    "color-no-invalid-hex": true,
    "comment-no-empty": true,
    "custom-property-no-missing-var-function": true,
    "declaration-block-no-duplicate-custom-properties": true,
    "declaration-block-no-duplicate-properties": [
      true,
      { ignore: ["consecutive-duplicates-with-different-syntaxes"] },
    ],
    "declaration-block-no-shorthand-property-overrides": true,
    "declaration-property-value-keyword-no-deprecated": true,
    "font-family-no-duplicate-names": true,
    "font-family-no-missing-generic-family-keyword": true,
    "function-calc-no-unspaced-operator": true,
    "function-linear-gradient-no-nonstandard-direction": true,
    "keyframe-block-no-duplicate-selectors": true,
    "keyframe-declaration-no-important": true,
    "media-feature-name-no-unknown": true,
    "media-feature-name-value-no-unknown": true,
    "media-query-no-invalid": true,
    "media-type-no-deprecated": true,
    "named-grid-areas-no-invalid": true,
    "nesting-selector-no-missing-scoping-root": true,
    "no-descending-specificity": true,
    "no-duplicate-at-import-rules": true,
    "no-duplicate-selectors": true,
    "no-empty-source": true,
    "no-invalid-double-slash-comments": true,
    "no-invalid-position-declaration": true,
    "no-irregular-whitespace": true,
    "property-no-deprecated": true,
    "property-no-unknown": true,
    "selector-anb-no-unmatchable": true,
    "selector-no-deprecated": true,
    "selector-no-invalid": true,
    "selector-no-unmatchable": true,
    "selector-pseudo-class-no-unknown": true,
    "selector-pseudo-element-no-unknown": true,
    "selector-type-no-unknown": [true, { ignore: ["custom-elements"] }],
    "string-no-newline": [
      true,
      { ignore: ["at-rule-preludes", "declaration-values"] },
    ],
    "syntax-string-no-invalid": true,
    "unit-no-unknown": true,

    // Sass-aware rules (stylelint-scss)
    "scss/at-if-no-null": true,
    "scss/at-mixin-no-risky-nesting-selector": true,
    "scss/at-rule-no-unknown": true,
    "scss/declaration-nested-properties-no-divided-groups": true,
    "scss/declaration-property-value-no-unknown": true,
    "scss/dimension-no-non-numeric-values": true,
    "scss/dollar-variable-no-missing-interpolation": true,
    "scss/function-no-unknown": [
      true,
      // Bootstrap's colour functions, loaded with Bootstrap's Sass in
      // application.scss, and the @functions defined in tokens/: utility-variables()
      // and mr-palette().
      {
        ignoreFunctions: [
          "shade-color",
          "tint-color",
          "shift-color",
          "utility-variables",
          "mr-palette",
        ],
      },
    ],
    "scss/function-quote-no-quoted-strings-inside": true,
    "scss/function-unquote-no-unquoted-strings-inside": true,
    // A variable updated inside an @each loop, such as $values in
    // utility-variables() in application.scss, is the usual Sass way to build a map.
    "scss/no-duplicate-dollar-variables": [
      true,
      { ignoreInsideAtRules: ["each"] },
    ],
    "scss/no-duplicate-load-rules": true,
    "scss/no-duplicate-mixins": true,
    "scss/no-unused-private-members": true,
    "scss/operator-no-unspaced": true,
  },
};
