// Copy of the translated pages, one dictionary per locale. Plain ESM with JSDoc types, so the same
// module runs in Next.js and in Node tests without a build step.
//
// To translate another page: add its keys to both dictionaries, add its path to `translatedPaths`
// in ./i18n.mjs and add the German route under src/app/(de)/de.

import de from './dictionaries/de.mjs'
import en from './dictionaries/en.mjs'

/** @typedef {'en' | 'de'} Locale */
/** @typedef {typeof en} Dictionary */

/** @type {Readonly<Record<Locale, Dictionary>>} */
const dictionaries = Object.freeze({ en: Object.freeze(en), de: Object.freeze(de) })

/**
 * The dictionary of a locale.
 * @param {Locale} locale
 * @returns {Dictionary}
 */
export function getDictionary(locale) {
  if (!Object.hasOwn(dictionaries, locale)) throw new RangeError(`unknown locale: ${String(locale)}`)
  return dictionaries[locale]
}
