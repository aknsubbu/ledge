import type { ReactNode } from 'react'
import type { ScreenName } from '../screens'
import { useUi } from '../store/ui'

// Icons are the wireframe nav SVG paths; settings is the one deliberate addition.
const ITEMS: { name: ScreenName; label: string; icon: ReactNode }[] = [
  { name: 'home', label: 'Home', icon: <path d="M4 11l8-7 8 7v9h-5v-6H9v6H4z" /> },
  {
    name: 'claude',
    label: 'Claude',
    icon: (
      <>
        <path d="M4 5h16v11H11l-5 4v-4H4z" />
        <path d="M8 10.5h.01M12 10.5h.01M16 10.5h.01" />
      </>
    ),
  },
  { name: 'dev', label: 'Dev', icon: <path d="M8 7l-5 5 5 5M16 7l5 5-5 5M14 5l-4 14" /> },
  { name: 'canvas', label: 'Canvas', icon: <path d="M4 20l1-5L16 4l4 4L9 19zM14 6l4 4" /> },
  {
    name: 'day',
    label: 'Day',
    icon: (
      <>
        <rect x="4" y="5" width="16" height="15" rx="3" />
        <path d="M4 10h16M8 3v4M16 3v4" />
      </>
    ),
  },
  {
    name: 'mac',
    label: 'Mac',
    icon: (
      <>
        <rect x="4" y="5" width="16" height="11" rx="2" />
        <path d="M2 20h20" />
      </>
    ),
  },
  {
    name: 'settings',
    label: 'Settings',
    icon: (
      <>
        <circle cx="12" cy="12" r="3" />
        <path d="M12 2v3M12 19v3M2 12h3M19 12h3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M4.9 19.1L7 17M17 7l2.1-2.1" />
      </>
    ),
  },
]

export default function Nav() {
  const screen = useUi((s) => s.screen)
  const go = useUi((s) => s.go)
  return (
    <nav>
      {ITEMS.map((it) => (
        <button
          key={it.name}
          type="button"
          data-s={it.name}
          aria-label={it.label}
          title={it.label}
          className={screen === it.name ? 'on' : undefined}
          onClick={() => go(it.name)}
        >
          <svg viewBox="0 0 24 24">{it.icon}</svg>
        </button>
      ))}
    </nav>
  )
}
