import type { ComponentType } from 'react'

export type ScreenName = 'home' | 'claude' | 'dev' | 'canvas' | 'day' | 'mac' | 'settings'

export const screens: Record<ScreenName, { load: () => Promise<{ default: ComponentType }> }> = {
  home: { load: () => import('./home') },
  claude: { load: () => import('./claude') },
  dev: { load: () => import('./dev') },
  canvas: { load: () => import('./canvas') },
  day: { load: () => import('./day') },
  mac: { load: () => import('./mac') },
  settings: { load: () => import('./settings') },
}
