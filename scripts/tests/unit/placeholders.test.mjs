// Placeholder copy may sit on a branch, but must never reach the live site. A push to master
// deploys, and CI runs `yarn test` before it builds the image, so the check is strict there.

import assert from 'node:assert/strict'
import { it } from 'node:test'

import { getDictionary } from '../../../src/content/index.mjs'

const release = /^refs\/heads\/(master|main)$/.test(process.env.GITHUB_REF ?? '')

it('no placeholder copy on master', { skip: !release && 'only enforced on master' }, () => {
  const open = ['en', 'de'].flatMap((locale) =>
    Object.entries(getDictionary(/** @type {'en' | 'de'} */ (locale)))
      .filter(([, value]) => /PLACEHOLDER|PLATZHALTER/.test(value))
      .map(([key]) => `${locale} ${key}`)
  )
  assert.deepEqual(open, [])
})
