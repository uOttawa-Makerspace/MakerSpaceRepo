import { counted } from "./counted.js";
import type { PluralForms } from "./counted.js";

interface DraftWords {
  ask: PluralForms;
  none: string;
  hidden: PluralForms;
}

// What a drafts button says before it acts on `total` drafts, `hidden` of them
// not on screen. `words` holds the ask, none and hidden texts.
export function draftQuestion(
  total: number,
  hidden: number,
  words: DraftWords,
  lang: string,
) {
  if (total === 0) return words.none;
  const ask = counted(words.ask, total, lang);
  return hidden ? `${ask} ${counted(words.hidden, hidden, lang)}` : ask;
}
