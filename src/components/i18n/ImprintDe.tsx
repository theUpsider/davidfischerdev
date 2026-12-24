'use client'

import { useEffect } from 'react'
import { useSplitContentDispatch } from '../SplitContentContext'
// German-only keys (the English body text is in src/pages/Imprint.tsx), so not via getDictionary.
import t from '@/content/dictionaries/de.mjs'

const sections = [
  'intro',
  'purpose',
  'controller',
  'website',
  'apps',
  'access',
  'delivery',
  'sharing',
  'retention',
  'rights',
  'security',
  'augustus',
  'contact',
  'changes'
] as const

export function ImprintDe() {
  const { setUpperContent, setLowerContent } = useSplitContentDispatch()

  useEffect(() => {
    setUpperContent(
      <div style={{ overflow: 'scroll', height: '100%', transition: 'all 0.5s ease' }}>
        <h1 style={{ overflowWrap: 'anywhere' }}>{t['imprint.h1']}</h1>
        {sections.map((section) => (
          <section key={section}>
            <h2 style={{ overflowWrap: 'anywhere' }}>{t[`imprint.${section}.heading`]}</h2>
            <p>{t[`imprint.${section}.text`]}</p>
            {section === 'controller' && <p>David Fischer, Bahnhofstraße 15, 87435 Kempten - theupsider@gmx.de</p>}
          </section>
        ))}
      </div>
    )
    setLowerContent(
      <div style={{ padding: '20px 0' }}>
        <h2>{t['imprint.summary.heading']}</h2>
        <p>{t['imprint.summary.text']}</p>
        <p>David Fischer, Bahnhofstraße 15, 87435 Kempten - theupsider@gmx.de</p>
      </div>
    )

    return () => {
      setUpperContent(null)
      setLowerContent(null)
    }
  }, [setUpperContent, setLowerContent])

  return null
}
