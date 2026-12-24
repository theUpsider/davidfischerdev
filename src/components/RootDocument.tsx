import type { Locale } from '@/content/index.mjs'

/** `<html>` and `<body>` of every page. Each route group renders it with its own language. */
export function RootDocument({ lang, children }: { lang: Locale; children: React.ReactNode }) {
  return (
    <html lang={lang}>
      <head>
        <link rel="alternate" type="application/rss+xml" title="David Fischer Blog RSS Feed" href="/feed.xml" />
        <script
          type="application/ld+json"
          dangerouslySetInnerHTML={{
            __html: JSON.stringify({
              '@context': 'https://schema.org',
              '@type': 'Person',
              name: 'David Fischer',
              url: 'https://davidfischer.dev',
              jobTitle: 'Software Engineer',
              description: 'Software Engineer specializing in web development, AI, and system architecture',
              sameAs: ['https://github.com/theUpsider', 'https://linkedin.com/in/david-fischer-824566155']
            })
          }}
        />
      </head>
      <body>{children}</body>
    </html>
  )
}
