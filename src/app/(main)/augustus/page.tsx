import { Metadata } from 'next'
import { ClientOnly } from '@/components/ClientOnly'
import Augustus from '@/pages/Augustus'

export const dynamic = 'force-dynamic'

export const metadata: Metadata = {
  title: 'Augustus',
  description:
    "Augustus is David Fischer's personal AI assistant: what it does, where it can go wrong, and how to reach David.",
  keywords: ['Augustus', 'AI assistant', 'David Fischer', 'contact'],
  openGraph: {
    title: 'Augustus | David Fischer',
    description:
      "Augustus is David Fischer's personal AI assistant: what it does, where it can go wrong, and how to reach David.",
    url: 'https://davidfischer.dev/augustus',
    siteName: 'David Fischer',
    images: [
      {
        url: '/images/og/default.svg',
        width: 1200,
        height: 630,
        alt: 'David Fischer Augustus'
      }
    ],
    locale: 'en_US',
    type: 'website'
  },
  twitter: {
    card: 'summary_large_image',
    title: 'Augustus | David Fischer',
    description:
      "Augustus is David Fischer's personal AI assistant: what it does, where it can go wrong, and how to reach David.",
    images: ['/images/og/default.svg'],
    site: '@theUpsider',
    creator: '@theUpsider'
  },
  alternates: {
    canonical: 'https://davidfischer.dev/augustus'
  }
}

export default function AugustusPage() {
  return (
    <ClientOnly>
      <Augustus />
    </ClientOnly>
  )
}
