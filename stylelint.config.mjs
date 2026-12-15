// Stylelint catches CSS mistakes (unknown properties and units, invalid hex
// colours, duplicate properties and selectors, empty blocks, broken grid area
// names). It does not enforce style or ordering, and it does not count hex
// colours or !important: spec/config/style_ratchet_spec.rb does that.
//
// The rules are written out here instead of extending a shared config, so no
// other package is needed. Only rules with no violations in the current
// stylesheets are on. Off until the stylesheets are fixed (each fix changes
// how pages look, so it needs screenshots): no-invalid-position-at-import-rule
// (Sass @import after rules; goes with moving to @use),
// no-descending-specificity, no-duplicate-selectors,
// declaration-block-no-duplicate-properties,
// declaration-block-no-shorthand-property-overrides,
// font-family-no-missing-generic-family-keyword, property-no-deprecated,
// declaration-property-value-keyword-no-deprecated.
// declaration-property-value-no-unknown stays off: it cannot read Sass
// variables and functions, and its Sass-aware version needs another package.

// Sass at-rules that plain CSS does not know.
const sassAtRules = [
  "use",
  "forward",
  "mixin",
  "include",
  "extend",
  "if",
  "else",
  "each",
  "for",
  "while",
  "function",
  "return",
  "content",
  "debug",
  "warn",
  "error",
  "at-root",
];

export default {
  customSyntax: "postcss-scss",
  rules: {
    // !default and !global are Sass variable flags
    "annotation-no-unknown": [
      true,
      { ignoreAnnotations: ["default", "global"] },
    ],
    "at-rule-descriptor-no-unknown": true,
    "at-rule-descriptor-value-no-unknown": true,
    "at-rule-no-deprecated": true,
    "at-rule-no-unknown": [true, { ignoreAtRules: sassAtRules }],
    "at-rule-prelude-no-invalid": [true, { ignoreAtRules: ["media"] }],
    "block-no-empty": true,
    "color-no-invalid-hex": true,
    "comment-no-empty": true,
    "custom-property-no-missing-var-function": true,
    "declaration-block-no-duplicate-custom-properties": true,
    "font-family-no-duplicate-names": true,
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
    "no-duplicate-at-import-rules": true,
    "no-empty-source": true,
    "no-invalid-double-slash-comments": true,
    "no-invalid-position-declaration": true,
    "no-irregular-whitespace": true,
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
  },
};
