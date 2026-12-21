import { describe, expect, it } from "vitest";
import postcss from "postcss";
import { iconFontDisplay } from "../../config/vite/icon_font_display.mjs";

const run = async (css) =>
  (await postcss([iconFontDisplay]).process(css, { from: undefined })).css;

describe("icon font display", () => {
  it("lets every Font Awesome face swap in instead of hiding the icons until it loads", async () => {
    const css = await run(`
      @font-face{font-family:"Font Awesome 7 Free";font-weight:900;font-display:block;src:url(a.woff2)}
      @font-face{font-family:FontAwesome;font-display:block;src:url(b.woff2)}`);
    expect(css).not.toContain("block");
    expect(css.match(/font-display:swap/g)).toHaveLength(2);
  });

  it("leaves the site's other fonts as they are", async () => {
    const face =
      "@font-face{font-family:Roboto;font-display:block;src:url(r.ttf)}";
    expect(await run(face)).toBe(face);
  });
});
