// The texts of one counted word, by the plural form of a language.
export type PluralForms = Partial<Record<Intl.LDMLPluralRule, string>> & {
  other: string;
};

// The words for a number: the plural form of the page's language, with the
// count where the text says "%{count}".
export function counted(forms: PluralForms, count: number, lang: string) {
  const form = forms[new Intl.PluralRules(lang).select(count)] ?? forms.other;
  return form.replace("%{count}", count.toLocaleString(lang));
}
