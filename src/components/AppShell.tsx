'use client'
import * as React from 'react'
import { ThemeProvider, useTheme } from './ThemeProvider'
import { darkTheme, lightTheme } from '../styles'
import { SplitContentProvider } from './SplitContentContext'
import { SplitContentRenderer } from './SplitContentRenderer'
import { useMediaQueryCustom } from './useMediaQueryCustom'
import { VerticalSettings } from './VerticalSettings'
import { VerticalMenu } from './VerticalMenu'

const initialTheme = lightTheme

const mainPadding = 'max(3%, 30px)'

const AppContent = ({ children, renderChildrenInline }: { children: React.ReactNode; renderChildrenInline: boolean }) => {
  const { theme, setTheme } = useTheme()
  const [barPosition, setBarPosition] = React.useState(0)
  const matches = useMediaQueryCustom()

  // Initialize theme from localStorage (priority) or system preference (fallback)
  React.useEffect(() => {
    if (typeof window !== 'undefined') {
      const storedTheme = localStorage.getItem('theme')
      
      if (storedTheme === 'dark') {
        setTheme(darkTheme)
      } else if (storedTheme === 'light') {
        setTheme(lightTheme)
      } else {
        // No user preference in localStorage - detect system preference
        const prefersDark = window.matchMedia('(prefers-color-scheme: dark)').matches
        setTheme(prefersDark ? darkTheme : lightTheme)
      }
    }
  }, [setTheme])

  const appStyle: React.CSSProperties = {
    backgroundColor: theme.palette.background.primary,
    color: theme.palette.text.primary,
    minHeight: '100vh', // Ensure it covers the full height
    ...(matches ? { minWidth: '100vw' } : { width: '100%', minWidth: 0, overflowX: 'hidden' })
  }

  return (
    <div style={appStyle}>
      <VerticalSettings matches={matches} />
      <div
        style={{
          display: 'flex',
          flexDirection: matches ? 'row' : 'column',
          marginLeft: matches ? mainPadding : 0,
          marginRight: matches ? mainPadding : 0,
          height: matches ? '100vh' : 'auto',
          minHeight: matches ? undefined : '100vh',
          borderLeft: matches ? `1px solid ${theme.palette.foreground.primary}` : 'none',
          borderRight: matches ? `1px solid ${theme.palette.foreground.primary}` : 'none',
          paddingLeft: matches ? 30 : 0
        }}>
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            paddingRight: matches ? 30 : 0,
            paddingLeft: matches ? 0 : 20,
            paddingTop: matches ? 0 : 12,
            minWidth: 0
          }}>
          <h1 style={matches ? undefined : { margin: '0 0 4px', fontSize: '1.55rem', lineHeight: 1.1 }}>
            DAVID FISCHER {new Date().getFullYear()}
          </h1>
          <h3 style={matches ? undefined : { margin: '0', fontSize: '0.95rem', fontWeight: 500 }}>Software Engineer</h3>
          {/*WEBSITE UNDER CONSTRUCTION */}
          {/* <h3>Website Under Construction</h3> */}
          <div
            style={{
              display: 'flex',
              gap: '15px',
              alignItems: 'center',
              marginTop: matches ? '10px' : '8px',
              marginBottom: matches ? '20px' : '12px'
            }}>
            <a
              href="https://www.linkedin.com/in/david-fischer-824566155/"
              target="_blank"
              rel="noopener noreferrer"
              style={{
                color: theme.palette.text.primary,
                transition: 'opacity 0.2s',
                display: 'flex',
                alignItems: 'center'
              }}
              onMouseEnter={(e) => (e.currentTarget.style.opacity = '0.7')}
              onMouseLeave={(e) => (e.currentTarget.style.opacity = '1')}>
              <svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
                <path d="M19 0h-14c-2.761 0-5 2.239-5 5v14c0 2.761 2.239 5 5 5h14c2.762 0 5-2.239 5-5v-14c0-2.761-2.238-5-5-5zm-11 19h-3v-11h3v11zm-1.5-12.268c-.966 0-1.75-.79-1.75-1.764s.784-1.764 1.75-1.764 1.75.79 1.75 1.764-.783 1.764-1.75 1.764zm13.5 12.268h-3v-5.604c0-3.368-4-3.113-4 0v5.604h-3v-11h3v1.765c1.396-2.586 7-2.777 7 2.476v6.759z" />
              </svg>
            </a>
            <a
              href="https://github.com/theUpsider"
              target="_blank"
              rel="noopener noreferrer"
              style={{
                color: theme.palette.text.primary,
                transition: 'opacity 0.2s',
                display: 'flex',
                alignItems: 'center'
              }}
              onMouseEnter={(e) => (e.currentTarget.style.opacity = '0.7')}
              onMouseLeave={(e) => (e.currentTarget.style.opacity = '1')}>
              <svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
                <path d="M12 0c-6.626 0-12 5.373-12 12 0 5.302 3.438 9.8 8.207 11.387.599.111.793-.261.793-.577v-2.234c-3.338.726-4.033-1.416-4.033-1.416-.546-1.387-1.333-1.756-1.333-1.756-1.089-.745.083-.729.083-.729 1.205.084 1.839 1.237 1.839 1.237 1.07 1.834 2.807 1.304 3.492.997.107-.775.418-1.305.762-1.604-2.665-.305-5.467-1.334-5.467-5.931 0-1.311.469-2.381 1.236-3.221-.124-.303-.535-1.524.117-3.176 0 0 1.008-.322 3.301 1.23.957-.266 1.983-.399 3.003-.404 1.02.005 2.047.138 3.006.404 2.291-1.552 3.297-1.23 3.297-1.23.653 1.653.242 2.874.118 3.176.77.84 1.235 1.911 1.235 3.221 0 4.609-2.807 5.624-5.479 5.921.43.372.823 1.102.823 2.222v3.293c0 .319.192.694.801.576 4.765-1.589 8.199-6.086 8.199-11.386 0-6.627-5.373-12-12-12z" />
              </svg>
            </a>
            <a
              href="https://www.youtube.com/@theupsider"
              target="_blank"
              rel="noopener noreferrer"
              style={{
                color: theme.palette.text.primary,
                transition: 'opacity 0.2s',
                display: 'flex',
                alignItems: 'center'
              }}
              onMouseEnter={(e) => (e.currentTarget.style.opacity = '0.7')}
              onMouseLeave={(e) => (e.currentTarget.style.opacity = '1')}>
              <svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
                <path d="M19.615 3.184c-3.604-.246-11.631-.245-15.23 0-3.897.266-4.356 2.62-4.385 8.816.029 6.185.484 8.549 4.385 8.816 3.6.245 11.626.246 15.23 0 3.897-.266 4.356-2.62 4.385-8.816-.029-6.185-.484-8.549-4.385-8.816zm-10.615 12.816v-8l8 3.993-8 4.007z" />
              </svg>
            </a>
          </div>
          <VerticalMenu
            matches={matches}
            barpositionCallback={(barPosition: number) => {
              setBarPosition(barPosition)
            }}
          />
        </div>
        <SplitContentRenderer barPosition={barPosition} matches={matches} renderChildrenInline={renderChildrenInline}>
          {children}
        </SplitContentRenderer>
      </div>
    </div>
  )
}

/**
 * `renderChildrenInline` renders the children straight into the visible content area
 * instead of the split-content pipeline. Use it only for server-rendered pages that do
 * not publish content through `useSplitContentDispatch` (e.g. the legal documents).
 */
export const AppShell = ({
  children,
  renderChildrenInline = false
}: {
  children: React.ReactNode
  renderChildrenInline?: boolean
}) => {
  return (
    <ThemeProvider initialTheme={initialTheme}>
      <SplitContentProvider>
        <AppContent renderChildrenInline={renderChildrenInline}>{children}</AppContent>
      </SplitContentProvider>
    </ThemeProvider>
  )
}
