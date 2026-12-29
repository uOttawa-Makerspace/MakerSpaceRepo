// The words for a number: the plural form of the page's language, with the
// count where the text says "%{count}".
export function counted(forms, count, lang) {
  const form = forms[new Intl.PluralRules(lang).select(count)] ?? forms.other;
  return form.replace("%{count}", count.toLocaleString(lang));
}
