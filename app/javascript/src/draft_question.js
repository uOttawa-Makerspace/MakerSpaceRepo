import { counted } from "./counted.js";

// What a drafts button says before it acts on `total` drafts, `hidden` of them
// not on screen. `words` holds the ask, none and hidden texts.
export function draftQuestion(total, hidden, words, lang) {
  if (total === 0) return words.none;
  const ask = counted(words.ask, total, lang);
  return hidden ? `${ask} ${counted(words.hidden, hidden, lang)}` : ask;
}
