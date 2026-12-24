import { AppShell } from '@/components/AppShell'
import { RootDocument } from '@/components/RootDocument'

export const dynamic = 'force-dynamic'

export default function MainLayout({ children }: { children: React.ReactNode }) {
  return (
    <RootDocument lang="en">
      <AppShell>{children}</AppShell>
    </RootDocument>
  )
}
