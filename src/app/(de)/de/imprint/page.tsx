import { ClientOnly } from '@/components/ClientOnly'
import { ImprintDe } from '@/components/i18n/ImprintDe'
import { pageMetadata } from '@/components/i18n/metadata'

export const metadata = pageMetadata('imprint', 'de')

export default function ImprintPageDe() {
  return (
    <ClientOnly>
      <ImprintDe />
    </ClientOnly>
  )
}
