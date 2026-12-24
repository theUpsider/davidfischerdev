import { ClientOnly } from '@/components/ClientOnly'
import { pageMetadata } from '@/components/i18n/metadata'
import Augustus from '@/pages/Augustus'

export const metadata = pageMetadata('augustus', 'de')

export default function AugustusPageDe() {
  return (
    <ClientOnly>
      <Augustus locale="de" />
    </ClientOnly>
  )
}
