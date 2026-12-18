import type { WidgetKey, WidgetModule } from './types'

export const widgets: Record<WidgetKey, { name: string; load: () => Promise<WidgetModule> }> = {
  clock: { name: 'Clock', load: () => import('./clock') },
  next: { name: 'Up next', load: () => import('./next') },
  claude: { name: 'AI sessions', load: () => import('./claude') },
  weather: { name: 'Weather', load: () => import('./weather') },
  tasks: { name: 'Tasks', load: () => import('./tasks') },
  focus: { name: 'Focus', load: () => import('./focus') },
  battery: { name: 'Battery', load: () => import('./battery') },
  system: { name: 'System', load: () => import('./system') },
  countdown: { name: 'Countdown', load: () => import('./countdown') },
  note: { name: 'Note', load: () => import('./note') },
}
