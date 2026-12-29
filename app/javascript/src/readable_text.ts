// Black or white text on an event, from the brightness of what is behind it.

// The least contrast text may have (WCAG 1.4.3).
const ENOUGH = 4.5;

const INKS = { dark: [0, 0, 0], light: [255, 255, 255] };

// The pages a faded event lets through: the light theme's and the dark one's.
const PAGES = [
  [255, 255, 255],
  [33, 37, 41],
];

// The colours a computed background names, as [r, g, b]; a transparent one is
// none.
export function rgbColours(text: string) {
  return [...text.matchAll(/rgba?\(([^)]*)\)/g)]
    .map(([, parts]) => parts.split(",").map(Number))
    .filter(([, , , alpha]) => alpha !== 0)
    .map((parts) => parts.slice(0, 3));
}

// The relative luminance of a colour, as WCAG defines it.
function luminance(colour: number[]) {
  const [r, g, b] = colour.map((channel) => {
    const share = channel / 255;
    return share <= 0.04045 ? share / 12.92 : ((share + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function contrast(one: number[], other: number[]) {
  const [low, high] = [luminance(one), luminance(other)].sort((a, b) => a - b);
  return (high + 0.05) / (low + 0.05);
}

// A colour of an element drawn at `opacity` over the page.
const seen = (colour: number[], page: number[], opacity: number) =>
  colour.map((channel, i) => channel * opacity + page[i] * (1 - opacity));

// The lowest contrast an ink has on any of the colours, over either page.
const worst = (ink: number[], colours: number[][], opacity: number) =>
  Math.min(
    ...PAGES.flatMap((page) =>
      colours.map((colour) =>
        contrast(seen(ink, page, opacity), seen(colour, page, opacity)),
      ),
    ),
  );

// "dark" or "light", the ink that reads best on every one of the colours, or
// "plate" when neither is readable on all of them (stripes of light and dark
// staff colours): the text then needs a background of its own.
export function inkFor(colours: number[][], opacity = 1) {
  const dark = worst(INKS.dark, colours, opacity);
  const light = worst(INKS.light, colours, opacity);
  if (Math.max(dark, light) < ENOUGH) return "plate";
  return dark > light ? "dark" : "light";
}

// Marks an event's element with the ink its text takes (data-ink, which the
// stylesheet reads). An event drawn without a background keeps the page's.
export function readableText(element: HTMLElement) {
  const { backgroundImage, backgroundColor } = getComputedStyle(element);
  const colours = rgbColours(
    backgroundImage === "none" ? backgroundColor : backgroundImage,
  );
  if (colours.length) {
    element.dataset.ink = inkFor(colours, Number(element.style.opacity || 1));
  }
}
