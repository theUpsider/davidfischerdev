import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import { getDictionary } from '../../../src/content/index.mjs'
import { detectLocale, localizedPath, parsePath, preferredLocale } from '../../../src/content/i18n.mjs'

describe('browser language', () => {
  it('is German only when the first language is German', () => {
    for (const languages of [['de'], ['de-DE', 'en'], ['de-AT'], ['DE-ch']]) assert.equal(detectLocale(languages), 'de')
    for (const languages of [['en-US', 'de'], ['fr-FR'], ['den'], [], undefined]) {
      assert.equal(detectLocale(languages), 'en')
    }
  })

  it('gives way to the remembered choice, ignoring unknown values', () => {
    assert.equal(preferredLocale('en', ['de-DE']), 'en')
    assert.equal(preferredLocale('de', ['en-US']), 'de')
    assert.equal(preferredLocale('fr', ['de-DE']), 'de')
    assert.equal(preferredLocale(null, ['en-US']), 'en')
  })
})

describe('paths', () => {
  it('prefixes only translated pages', () => {
    assert.equal(localizedPath('/augustus', 'de'), '/de/augustus')
    assert.equal(localizedPath('/augustus', 'en'), '/augustus')
    assert.equal(localizedPath('/about', 'de'), '/about')
  })

  it('reads locale and page from a pathname', () => {
    assert.deepEqual(parsePath('/de/imprint'), { locale: 'de', path: '/imprint', translated: true })
    assert.deepEqual(parsePath('/augustus'), { locale: 'en', path: '/augustus', translated: true })
    assert.deepEqual(parsePath('/design'), { locale: 'en', path: '/design', translated: false })
  })
})

describe('dictionaries', () => {
  it('have a German value for every English key and no empty value', () => {
    const en = getDictionary('en')
    const de = getDictionary('de')
    assert.deepEqual(
      Object.keys(en).filter((key) => !(key in de)),
      []
    )
    for (const value of [...Object.values(en), ...Object.values(de)]) assert.notEqual(value.trim(), '')
  })
})
