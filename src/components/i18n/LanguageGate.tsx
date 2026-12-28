'use client'

import { useEffect, useState } from 'react'
import { localizedPath, preferredLocale, STORAGE_KEY } from '@/content/i18n.mjs'

function storedLocale() {
  try {
    return localStorage.getItem(STORAGE_KEY)
  } catch {
    return null // storage blocked: fall back to the browser language
  }
}

/**
 * Wraps the English version of a translated page. Sends visitors who prefer German to the /de URL
 * before anything of the page is shown. A full page load, so `<html lang>` comes from the server.
 */
export function LanguageGate({ path, children }: { path: string; children: React.ReactNode }) {
  const [show, setShow] = useState(false)

  useEffect(() => {
    if (preferredLocale(storedLocale(), navigator.languages) === 'de') {
      window.location.replace(localizedPath(path, 'de') + window.location.search + window.location.hash)
    } else {
      setShow(true)
    }
  }, [path])

  return show ? <>{children}</> : null
}
