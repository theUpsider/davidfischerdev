'use client'
import { useEffect } from 'react'
import { useSplitContentDispatch } from '../components/SplitContentContext'
import { getDictionary, type Locale } from '../content/index.mjs'
import { localizedPath } from '../content/i18n.mjs'

const Augustus = ({ locale = 'en' }: { locale?: Locale }) => {
  const { setUpperContent, setLowerContent } = useSplitContentDispatch()

  useEffect(() => {
    const t = getDictionary(locale)

    const upperContent = (
      <div
        style={{
          overflow: 'scroll',
          height: '100%',
          paddingLeft: '1.5rem',
          paddingRight: '1.5rem',
          overflowWrap: 'anywhere',
          transition: 'all 0.5s ease'
        }}>
        <h1 style={{ overflowWrap: 'normal' }}>{t['augustus.h1']}</h1>
        <p>{t['augustus.body.1']}</p>
        <h2>{t['augustus.does.heading']}</h2>
        <p>{t['augustus.does.text']}</p>
      </div>
    )

    const box = { padding: '1rem', border: '1px solid #484a4d', borderRadius: '4px' }

    const lowerContent = (
      <div style={{ padding: '20px 1.5rem', overflowWrap: 'anywhere' }}>
        <h2>{t['augustus.rules.heading']}</h2>
        <ol>
          <li>{t['augustus.rules.1']}</li>
          <li>{t['augustus.rules.2']}</li>
          <li>{t['augustus.rules.3']}</li>
          <li>{t['augustus.rules.4']}</li>
        </ol>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '2rem', marginTop: '1rem' }}>
          <div style={box}>
            <h3>{t['augustus.privacy.heading']}</h3>
            <p>{t['augustus.privacy.text']}</p>
            <p>
              <a href={localizedPath('/imprint', locale)}>{t['augustus.privacy.link']}</a>
            </p>
          </div>

          <div style={box}>
            <h3>{t['augustus.noai.heading']}</h3>
            <p>{t['augustus.noai.text']}</p>
          </div>

          <div style={box}>
            <h3>{t['augustus.contact.heading']}</h3>
            <p>{t['augustus.contact.text']}</p>
            <p>
              <a href="/contact">{t['augustus.contact.link']}</a>
            </p>
          </div>
        </div>
        <p>{t['augustus.updated']}</p>
      </div>
    )

    setUpperContent(upperContent)
    setLowerContent(lowerContent)

    return () => {
      setUpperContent(null)
      setLowerContent(null)
    }
  }, [locale, setUpperContent, setLowerContent])

  return null
}

export default Augustus
