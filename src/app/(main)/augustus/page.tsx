import { Metadata } from 'next'
import { ClientOnly } from '@/components/ClientOnly'
import Augustus from '@/pages/Augustus'

export const dynamic = 'force-dynamic'

export const metadata: Metadata = {
  title: 'Augustus',
  description:
    "Meet David Fischer's personal AI assistant and learn when to contact David directly.",
  keywords: ['Augustus', 'AI assistant', 'David Fischer', 'contact'],
  openGraph: {
    title: 'Augustus | David Fischer',
    description:
      "Meet David Fischer's personal AI assistant and learn when to contact David directly.",
    url: 'https://davidfischer.dev/augustus',
    siteName: 'David Fischer',
    images: [
      {
        url: '/images/og/default.svg',
        width: 1200,
        height: 630,
        alt: 'David Fischer, Software Engineer'
      }
    ],
    locale: 'en_US',
    type: 'website'
  },
  twitter: {
    card: 'summary_large_image',
    title: 'Augustus | David Fischer',
    description:
      "Meet David Fischer's personal AI assistant and learn when to contact David directly.",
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
