import type { Metadata } from 'next'
import { getDictionary, type Locale } from '@/content/index.mjs'
import { localizedPath } from '@/content/i18n.mjs'

const siteUrl = 'https://davidfischer.dev'

/** hreflang set of a translated page; x-default is the URL that picks the language itself. */
export const languageAlternates = (path: string) => ({
  en: `${siteUrl}${path}`,
  de: `${siteUrl}${localizedPath(path, 'de')}`,
  'x-default': `${siteUrl}${path}`
})

export function pageMetadata(page: 'augustus' | 'imprint', locale: Locale): Metadata {
  const dictionary = getDictionary(locale)
  const title = dictionary[`seo.${page}.title`]
  const description = dictionary[`seo.${page}.desc`]
  const url = `${siteUrl}${localizedPath(`/${page}`, locale)}`
  const images = ['/images/og/default.svg']

  return {
    title,
    description,
    openGraph: {
      title: `${title} | David Fischer`,
      description,
      url,
      siteName: 'David Fischer',
      images: [{ url: images[0], width: 1200, height: 630, alt: 'David Fischer, Software Engineer' }],
      locale: locale === 'de' ? 'de_DE' : 'en_US',
      type: 'website'
    },
    twitter: {
      card: 'summary_large_image',
      title: `${title} | David Fischer`,
      description,
      images,
      site: '@theUpsider',
      creator: '@theUpsider'
    },
    alternates: { canonical: url, languages: languageAlternates(`/${page}`) },
    ...(page === 'augustus' ? { keywords: ['Augustus', 'AI assistant', 'David Fischer', 'contact'] } : {}),
    ...(page === 'imprint' ? { robots: { index: false, follow: true } } : {})
  }
}
