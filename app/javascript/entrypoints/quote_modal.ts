import { pageLanguage } from "../src/page_locale.js";

// An amount's field, or anything else whose text is the amount.
interface Amount {
  value?: string | number;
  textContent?: string | null;
}

function parseVal(el: Amount) {
  const valStr = el.value !== undefined ? el.value : el.textContent;
  const val = parseFloat(valStr as string);
  return isNaN(val) ? 0.0 : val;
}

// Amounts are added as whole numbers, never as floats: as floats 0.53 x 148.5
// is 78.70499..., which rounds to 78.70 where the saved quote shows 78.71.
// Prices count in cents and quantities in ten-thousandths, the scales the quote
// is saved at; so a parts fee counts in millionths of a dollar.
const MILLIONTHS_PER_CENT = 10000;

function roundHalfAwayFromZero(value: number) {
  return Math.sign(value) * Math.round(Math.abs(value));
}

// A typed value in whole units of 10^-places, rounded half away from zero as
// the database rounds it when the quote is saved. The decimal digits are
// shifted as text, so 1.005 is 100.5 hundredths, not 100.49999...
function toUnits(value: number, places: number) {
  if (!Number.isFinite(value)) return value;
  const [digits, exponent = "0"] = String(value).split("e");
  return roundHalfAwayFromZero(
    Number(`${digits}e${Number(exponent) + places}`),
  );
}

const cents = (el: Amount) => toUnits(parseVal(el), 2);

// A whole number of cents as the page's language writes it, without thousands
// separators: "1234.50" on an English page, "1234,50" on a French one.
function centsText(amount: number, target: Element) {
  const text = (amount / 100).toFixed(2);
  return pageLanguage(target) === "fr" ? text.replace(".", ",") : text;
}

const NONE = { value: 0 };

const sum = (amounts: number[]) =>
  amounts.reduce((total, amount) => total + amount, 0);
const feeMillionths = (el: Amount) => cents(el) * MILLIONTHS_PER_CENT;

// One task card in millionths: the base fee, quantity times price, and options.
function cardMillionths(card: Element) {
  const field = (selector: string) =>
    card.querySelector<HTMLInputElement>(selector) || NONE;
  const qty = toUnits(parseVal(field(".service-qty")), 4);
  const price = cents(field(".service-price"));
  const options = [...card.querySelectorAll<HTMLInputElement>(".option-price")];
  return sum([
    feeMillionths(field(".base-fee")),
    qty * price,
    ...options.map(feeMillionths),
  ]);
}

function calculateTotal() {
  const cards = [...document.querySelectorAll(".card")];
  const lineItems = [
    ...document.querySelectorAll<HTMLInputElement>(
      ".line-item .line-item-price",
    ),
  ];
  const total = sum([
    ...cards.map(cardMillionths),
    ...lineItems.map(feeMillionths),
  ]);

  const totalValue = document.getElementById("quote-total-value")!;
  totalValue.textContent = centsText(
    roundHalfAwayFromZero(total / MILLIONTHS_PER_CENT),
    totalValue,
  );
}

// A typed amount written back to two places when the field loses focus.
function formatField(el: HTMLInputElement) {
  if (el.value !== "") el.value = (cents(el) / 100).toFixed(2);
}

// An amount field recomputes the total as it is typed, and is written back to
// two places when it loses focus.
function watchAmount(el: HTMLInputElement) {
  el.addEventListener("input", calculateTotal);
  el.addEventListener("blur", () => {
    formatField(el);
    calculateTotal();
  });
}

function watchDelete(btn: Element) {
  btn.addEventListener("click", (e) => {
    (e.target as Element).closest(".line-item")!.remove();
    calculateTotal();
  });
}

// A new, empty line item from the hidden template, numbered by the time.
function addLineItem() {
  const template = document.getElementById("new-line-item-template");
  if (!template) return;

  const clone = template.cloneNode(true) as HTMLElement;
  clone.removeAttribute("id");
  clone.style.display = "flex";
  clone.innerHTML = clone.innerHTML.replace(
    /__INDEX__/g,
    Date.now() as unknown as string,
  );
  clone.querySelectorAll("input").forEach((input) => (input.value = ""));
  watchDelete(clone.querySelector(".line-item-delete")!);
  document.getElementById("line-items-container")!.appendChild(clone);
  clone
    .querySelectorAll<HTMLInputElement>(".line-item-price")
    .forEach(watchAmount);
}

function initEventListeners() {
  document
    .querySelectorAll<HTMLInputElement>(".money-input, .service-qty")
    .forEach(watchAmount);
  document.querySelectorAll(".line-item-delete").forEach(watchDelete);
  document
    .getElementById("new-line-item")
    ?.addEventListener("click", addLineItem);
}

// The modal DOM is static, so wire it up as soon as the script runs rather
// than at the end of Bootstrap's fade ("shown.bs.modal"); otherwise input
// typed during the 300 ms transition is never recomputed.
// Guard so a re-evaluated script (Turbo) cannot attach handlers twice.
const modal = document.getElementById("quote-modal");
if (modal && !modal.dataset.quoteModalReady) {
  modal.dataset.quoteModalReady = "true";
  initEventListeners();
  calculateTotal();
}
