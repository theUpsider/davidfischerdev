import { MetadataRoute } from 'next'
import { getAllPosts } from './actions/blogActions'
import { languageAlternates } from '@/components/i18n/metadata'
import { localizedPath, translatedPaths } from '@/content/i18n.mjs'

export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const baseUrl = 'https://davidfischer.dev'

  // Static pages
  const staticPages = [
    '',
    '/about',
    '/contact',
    '/projects',
    '/research',
    '/augustus',
    '/projects/major-system',
    '/imprint',
    '/discordbot/terms',
    '/discordbot/privacy',
    '/media',
    '/blog'
  ].flatMap((route) => {
    const entry = {
      url: `${baseUrl}${route}`,
      lastModified: new Date().toISOString(),
      changeFrequency: 'weekly' as const,
      priority: route === '' ? 1 : route === '/blog' ? 0.9 : 0.8
    }
    if (!translatedPaths.includes(route)) return [entry]
    const alternates = { languages: languageAlternates(route) }
    return [
      { ...entry, alternates },
      { ...entry, url: `${baseUrl}${localizedPath(route, 'de')}`, alternates }
    ]
  })

  // Get all blog posts
  const posts = await getAllPosts()
  const blogPages = posts.map((post) => ({
    url: `${baseUrl}/blog/${post.slug}`,
    lastModified: new Date(post.updatedAt).toISOString(),
    changeFrequency: 'monthly' as const,
    priority: 0.7
  }))

  return [...staticPages, ...blogPages]
}
