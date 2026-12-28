import { ClientOnly } from '@/components/ClientOnly'
import { LanguageGate } from '@/components/i18n/LanguageGate'
import { pageMetadata } from '@/components/i18n/metadata'
import Imprint from '@/pages/Imprint'

export const dynamic = 'force-dynamic'

export const metadata = pageMetadata('imprint', 'en')

export default function ImprintPage() {
  return (
    <ClientOnly>
      <LanguageGate path="/imprint">
        <Imprint />
      </LanguageGate>
    </ClientOnly>
  )
}
