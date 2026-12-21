// A PostCSS plugin for the Vite build: Font Awesome's @font-face rules ask for
// font-display: block, which hides every icon until its font has downloaded
// (up to three seconds on a slow connection) and fails Lighthouse's font-display
// check. They are given font-display: swap: the page draws at once and each
// icon appears as soon as its font arrives. Only Font Awesome's faces change.
const FONT_AWESOME = /font\s*awesome/i;

export const iconFontDisplay = {
  postcssPlugin: "icon-font-display",
  AtRule: {
    "font-face": (rule) => {
      let family = "";
      rule.walkDecls("font-family", (decl) => (family = decl.value));
      if (!FONT_AWESOME.test(family)) return;
      rule.walkDecls("font-display", (decl) => (decl.value = "swap"));
    },
  },
};
