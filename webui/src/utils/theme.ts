export const THEME_META_COLORS = {
  light: '#EAF9FB',
  dark: '#050B12',
} as const

export function applyThemeToDocument(isDarkMode: boolean) {
  const root = document.documentElement

  root.classList.toggle('dark', isDarkMode)
  root.dataset.theme = isDarkMode ? 'dark' : 'light'
  root.style.colorScheme = isDarkMode ? 'dark' : 'light'

  document
    .getElementById('theme-color')
    ?.setAttribute('content', isDarkMode ? THEME_META_COLORS.dark : THEME_META_COLORS.light)
}
