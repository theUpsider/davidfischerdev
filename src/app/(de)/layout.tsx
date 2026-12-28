import { AppShell } from '@/components/AppShell'
import { RootDocument } from '@/components/RootDocument'

export const dynamic = 'force-dynamic'

export default function GermanLayout({ children }: { children: React.ReactNode }) {
  return (
    <RootDocument lang="de">
      <AppShell>{children}</AppShell>
    </RootDocument>
  )
}
