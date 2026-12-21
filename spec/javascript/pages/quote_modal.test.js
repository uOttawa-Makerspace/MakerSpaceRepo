// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

// The staff quote modal's running total, written in the page's language.
const MODAL = `
<div id="quote-modal">
  <div class="card">
    <input class="money-input base-fee" value="10">
    <input class="service-qty" value="2.5">
    <input class="money-input service-price" value="1000.1">
    <input class="money-input option-price" value="2">
  </div>
  <div class="line-item"><input class="money-input line-item-price" value="0.4"></div>
  <span id="quote-total-value">0.00</span>
</div>`;

async function openModal(lang, body = MODAL) {
  document.documentElement.setAttribute("lang", lang);
  document.body.innerHTML = body;
  vi.resetModules();
  await import("../../../app/javascript/entrypoints/quote_modal.js");
  return document.getElementById("quote-total-value");
}

afterEach(() => {
  document.documentElement.removeAttribute("lang");
  document.body.innerHTML = "";
});

describe("quote modal total", () => {
  it("writes the total with a decimal point on an English page", async () => {
    expect((await openModal("en")).textContent).toBe("2512.65");
  });

  it("writes the total with a decimal comma on a French page", async () => {
    expect((await openModal("fr")).textContent).toBe("2512,65");
  });

  it("writes an empty quote as 0.00 in English and 0,00 in French", async () => {
    const empty = `<div id="quote-modal"><span id="quote-total-value"></span></div>`;
    expect((await openModal("en", empty)).textContent).toBe("0.00");
    expect((await openModal("fr", empty)).textContent).toBe("0,00");
  });

  it("writes the total in English on a page without a language", async () => {
    expect((await openModal("")).textContent).toBe("2512.65");
  });

  // One line item holds the whole total, or a quantity times a price.
  const single = (price) =>
    `<div id="quote-modal"><div class="line-item"><input class="line-item-price" value="${price}"></div>` +
    `<span id="quote-total-value"></span></div>`;
  const product = (qty, price) =>
    `<div id="quote-modal"><div class="card"><input class="service-qty" value="${qty}">` +
    `<input class="service-price" value="${price}"></div><span id="quote-total-value"></span></div>`;
  // Each amount rounded half away from zero to the cent, as the saved quote
  // rounds it; a float sum rounded by toFixed would show 2.67, 1.00, 78.70 and
  // 21.97 for the first four.
  const cases = [
    ["2.675", single("2.675"), "2.68"],
    ["1.005", single("1.005"), "1.01"],
    ["148.5 x 0.53", product("148.5", "0.53"), "78.71"],
    ["146.5 x 0.15", product("146.5", "0.15"), "21.98"],
    ["1.5 x 1.785 (the price saved as 1.79)", product("1.5", "1.785"), "2.69"],
    ["0", single("0"), "0.00"],
    ["-3.335", single("-3.335"), "-3.34"],
    ["1234.5", single("1234.5"), "1234.50"],
    ["1e400", single("1e400"), "Infinity"],
  ];

  it.each(cases)(
    "rounds %s to the cent on an English page",
    async (_name, body, text) => {
      expect((await openModal("en", body)).textContent).toBe(text);
    },
  );

  it.each(cases)(
    "rounds %s to the cent on a French page, with a comma",
    async (_name, body, text) => {
      expect((await openModal("fr", body)).textContent).toBe(
        text.replace(".", ","),
      );
    },
  );

  it("adds a half-cent parts fee to cents exactly, like the saved total", async () => {
    const body =
      `<div id="quote-modal"><div class="card"><input class="base-fee" value="10.1">` +
      `<input class="service-qty" value="146.5"><input class="service-price" value="0.15">` +
      `<input class="option-price" value="0.1"><input class="option-price" value="0.2"></div>` +
      `<div class="line-item"><input class="line-item-price" value="4.35"></div>` +
      `<span id="quote-total-value"></span></div>`;
    expect((await openModal("en", body)).textContent).toBe("36.73");
  });

  it("writes a typed amount back to the cent, half up, when the field loses focus", async () => {
    await openModal("en");
    const price = document.querySelector(".line-item-price");
    price.value = "1.005";
    price.dispatchEvent(new Event("blur"));
    expect(price.value).toBe("1.01");
    price.value = "";
    price.dispatchEvent(new Event("blur"));
    expect(price.value).toBe("");
  });

  it("recomputes the total in French as a price is typed", async () => {
    const total = await openModal("fr");
    const price = document.querySelector(".line-item-price");
    price.value = "1.25";
    price.dispatchEvent(new Event("input"));
    expect(total.textContent).toBe("2513,50");
  });
});

describe("quote modal amounts", () => {
  const total = () => document.getElementById("quote-total-value").textContent;

  it("reads an amount shown as text rather than typed into a field", async () => {
    const body =
      `<div id="quote-modal"><div class="card"><span class="option-price">3.5</span></div>` +
      `<span id="quote-total-value"></span></div>`;
    expect((await openModal("en", body)).textContent).toBe("3.50");
  });

  it("counts a card without a quantity or a price by its base fee alone", async () => {
    const body =
      `<div id="quote-modal"><div class="card"><input class="base-fee" value="4"></div>` +
      `<div class="card"><input class="service-qty" value="3"></div>` +
      `<div class="card"><input class="service-price" value="5"></div>` +
      `<span id="quote-total-value"></span></div>`;
    expect((await openModal("en", body)).textContent).toBe("4.00");
  });

  it("counts a field that is empty or not a number as zero", async () => {
    const line = (price) =>
      `<div id="quote-modal"><div class="line-item"><input class="line-item-price" value="${price}"></div>` +
      `<span id="quote-total-value"></span></div>`;
    expect((await openModal("en", line("abc"))).textContent).toBe("0.00");
    expect((await openModal("en", line(""))).textContent).toBe("0.00");
  });

  it("recomputes the total as a quantity is typed and when it loses focus", async () => {
    await openModal("en");
    const qty = document.querySelector(".service-qty");
    qty.value = "3";
    qty.dispatchEvent(new Event("input"));
    expect(total()).toBe("3012.70");
    qty.value = "1.234";
    qty.dispatchEvent(new Event("blur"));
    expect(qty.value).toBe("1.23");
    expect(total()).toBe("1242.52");
  });
});

describe("quote modal line items", () => {
  const LINE_ITEMS = `
<div id="quote-modal">
  <div id="line-items-container">
    <div class="line-item">
      <input name="job_quote_line_items[0][description]" value="Glue">
      <input class="money-input line-item-price" name="job_quote_line_items[0][price]" value="2.50">
      <button class="line-item-delete" type="button"><i class="fa-solid fa-trash-can"></i></button>
    </div>
  </div>
  <button type="button" id="new-line-item"></button>
  <div class="line-item" id="new-line-item-template" style="display: none;">
    <input name="job_quote_line_items[__INDEX__][description]" value="template">
    <input class="money-input line-item-price" name="job_quote_line_items[__INDEX__][price]" value="9">
    <button class="line-item-delete" type="button"><i class="fa-solid fa-trash-can"></i></button>
  </div>
  <span id="quote-total-value"></span>
</div>`;

  const total = () => document.getElementById("quote-total-value").textContent;
  const items = () => [
    ...document.querySelectorAll("#line-items-container .line-item"),
  ];
  const addItem = () => document.getElementById("new-line-item").click();

  it("counts the hidden template's price in the total", async () => {
    expect((await openModal("en", LINE_ITEMS)).textContent).toBe("11.50");
  });

  it("removes a line item and its price when its delete button is clicked", async () => {
    await openModal("en", LINE_ITEMS);
    items()[0].querySelector(".line-item-delete").click();
    expect(items()).toHaveLength(0);
    expect(total()).toBe("9.00");
  });

  it("adds an empty, visible line item numbered by the current time", async () => {
    vi.spyOn(Date, "now").mockReturnValue(1700000000000);
    await openModal("en", LINE_ITEMS);
    addItem();

    expect(items()).toHaveLength(2);
    const added = items()[1];
    expect(added.hasAttribute("id")).toBe(false);
    expect(added.style.display).toBe("flex");
    expect([...added.querySelectorAll("input")].map((i) => i.name)).toEqual([
      "job_quote_line_items[1700000000000][description]",
      "job_quote_line_items[1700000000000][price]",
    ]);
    expect([...added.querySelectorAll("input")].map((i) => i.value)).toEqual([
      "",
      "",
    ]);
    expect(total()).toBe("11.50");
  });

  it("counts an added line item's price as it is typed and formats it on blur", async () => {
    await openModal("fr", LINE_ITEMS);
    addItem();
    const price = items()[1].querySelector(".line-item-price");
    price.value = "1.5";
    price.dispatchEvent(new Event("input"));
    expect(total()).toBe("13,00");
    price.value = "1.255";
    price.dispatchEvent(new Event("blur"));
    expect(price.value).toBe("1.26");
    expect(total()).toBe("12,76");
  });

  it("removes an added line item and its price", async () => {
    await openModal("en", LINE_ITEMS);
    addItem();
    const price = items()[1].querySelector(".line-item-price");
    price.value = "4";
    price.dispatchEvent(new Event("input"));
    expect(total()).toBe("15.50");
    items()[1].querySelector(".line-item-delete").click();
    expect(items()).toHaveLength(1);
    expect(total()).toBe("11.50");
  });

  it("adds nothing when the page has no line item template", async () => {
    await openModal(
      "en",
      LINE_ITEMS.replace('id="new-line-item-template"', 'id="other"'),
    );
    addItem();
    expect(items()).toHaveLength(1);
  });

  it("works on a modal without a new line item button", async () => {
    const body = LINE_ITEMS.replace('id="new-line-item"', 'id="other-button"');
    expect((await openModal("en", body)).textContent).toBe("11.50");
  });
});

describe("quote modal loading", () => {
  it("does nothing on a page without the quote modal", async () => {
    const body = `<span id="quote-total-value">unchanged</span>`;
    expect((await openModal("en", body)).textContent).toBe("unchanged");
  });

  it("wires the modal once when the script runs again", async () => {
    const total = await openModal("en");
    expect(document.getElementById("quote-modal").dataset.quoteModalReady).toBe(
      "true",
    );
    total.textContent = "unchanged";
    vi.resetModules();
    await import("../../../app/javascript/entrypoints/quote_modal.js");
    expect(total.textContent).toBe("unchanged");

    // Each recompute looks the total up once: one handler, not two.
    const lookups = vi.spyOn(document, "getElementById");
    const price = document.querySelector(".line-item-price");
    price.value = "1.25";
    price.dispatchEvent(new Event("input"));
    expect(total.textContent).toBe("2513.50");
    expect(
      lookups.mock.calls.filter(([id]) => id === "quote-total-value"),
    ).toHaveLength(1);
  });
});
