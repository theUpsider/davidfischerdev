'use client'

import { usePathname } from 'next/navigation'
import Button from '../Button'
import { getDictionary } from '@/content/index.mjs'
import { localizedPath, parsePath, STORAGE_KEY } from '@/content/i18n.mjs'

/** Button to the other language. Only shown on pages that have one. */
export function LanguageSwitch() {
  const { locale, path, translated } = parsePath(usePathname() ?? '/')
  if (!translated) return null

  const other = locale === 'de' ? 'en' : 'de'
  const switchLanguage = () => {
    try {
      localStorage.setItem(STORAGE_KEY, other)
    } catch {
      // storage blocked: the switch still works, it is just not remembered
    }
    window.location.assign(localizedPath(path, other))
  }

  return (
    <span lang={other} style={{ marginRight: 10, whiteSpace: 'nowrap' }}>
      <Button onClick={switchLanguage}>{getDictionary(locale)['ui.lang.switchTo']}</Button>
    </span>
  )
}
