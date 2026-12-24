// The plural form of the page's language for the count, with the count in it.
function counted(forms, count, lang) {
  const form = forms[new Intl.PluralRules(lang).select(count)] ?? forms.other;
  return form.replace("%{count}", count.toLocaleString(lang));
}

// What a drafts button says before it acts on `total` drafts, `hidden` of them
// not on screen. `words` holds the ask, none and hidden texts.
export function draftQuestion(total, hidden, words, lang) {
  if (total === 0) return words.none;
  const ask = counted(words.ask, total, lang);
  return hidden ? `${ask} ${counted(words.hidden, hidden, lang)}` : ask;
}
