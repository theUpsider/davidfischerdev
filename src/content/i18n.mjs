// Locale rules. English lives at the plain path, German under /de. The plain path is what gets
// linked from outside, so it picks the language: the remembered choice first, else the browser.
// A /de URL is an explicit choice and is never redirected.

/** @typedef {import('./index.mjs').Locale} Locale */

/** @type {readonly Locale[]} */
export const locales = Object.freeze(/** @type {Locale[]} */ (['en', 'de']))

/** English paths of the pages that exist in both languages. */
export const translatedPaths = Object.freeze(['/augustus', '/imprint'])

/** localStorage key of the language chosen with the button. No cookie. */
export const STORAGE_KEY = 'lang'

/**
 * German if the first browser language is German, otherwise English.
 * @param {readonly string[] | undefined} languages
 * @returns {Locale}
 */
export function detectLocale(languages) {
  return /^de(-|$)/i.test(languages?.[0] ?? '') ? 'de' : 'en'
}

/**
 * @param {string | null | undefined} stored
 * @param {readonly string[] | undefined} languages
 * @returns {Locale}
 */
export function preferredLocale(stored, languages) {
  return stored === 'de' || stored === 'en' ? stored : detectLocale(languages)
}

/**
 * The URL path of a page in a locale. Pages without a translation keep their English path.
 * @param {string} path English path
 * @param {Locale} locale
 */
export function localizedPath(path, locale) {
  return locale === 'de' && translatedPaths.includes(path) ? `/de${path}` : path
}

/**
 * @param {string} pathname
 * @returns {{ locale: Locale, path: string, translated: boolean }}
 */
export function parsePath(pathname) {
  const german = /^\/de(?=\/|$)/.test(pathname)
  const path = german ? pathname.slice(3) || '/' : pathname
  return { locale: german ? 'de' : 'en', path, translated: translatedPaths.includes(path) }
}
