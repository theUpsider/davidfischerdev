import { useTheme } from './ThemeProvider'
import { darkTheme, lightTheme } from '../styles'
import Button from './Button'
import { LanguageSwitch } from './i18n/LanguageSwitch'

export const VerticalSettings = ({ matches }: { matches: boolean }) => {
  const { theme, setTheme } = useTheme()
  const isDark = theme.palette.type === 'dark'

  const toggleTheme = () => {
    if (isDark) {
      setTheme(lightTheme)
      localStorage.setItem('theme', 'light')
    } else {
      setTheme(darkTheme)
      localStorage.setItem('theme', 'dark')
    }
  }
  return (
    <div
      style={{
        position: matches ? 'absolute' : 'static',
        bottom: matches ? 200 : undefined,
        left: matches ? 30 : undefined,
        rotate: matches ? '-90deg' : '0deg',
        transformOrigin: matches ? 'left' : undefined,
        padding: matches ? undefined : '12px 20px 0',
        display: matches ? undefined : 'flex',
        justifyContent: matches ? undefined : 'flex-end'
      }}>
      <div style={{ display: 'flex', flexDirection: 'row', alignItems: 'center' }}>
        {matches && (
          <p
            style={{
              marginRight: 20,
              fontWeight: 'bold'
            }}>
            SETTINGS
          </p>
        )}
        <LanguageSwitch />
        <Button onClick={() => toggleTheme()}>{isDark ? 'LIGHT MODE' : 'DARK MODE'}</Button>
      </div>
    </div>
  )
}
