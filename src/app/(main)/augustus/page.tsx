import { ClientOnly } from '@/components/ClientOnly'
import { LanguageGate } from '@/components/i18n/LanguageGate'
import { pageMetadata } from '@/components/i18n/metadata'
import Augustus from '@/pages/Augustus'

export const dynamic = 'force-dynamic'

export const metadata = pageMetadata('augustus', 'en')

export default function AugustusPage() {
  return (
    <ClientOnly>
      <LanguageGate path="/augustus">
        <Augustus />
      </LanguageGate>
    </ClientOnly>
  )
}
