import type { ReactNode } from 'react'
import { waitingCount } from '../lib/requests'
import type { ScreenName } from '../screens'
import { useSlice } from '../store/store'
import { useUi } from '../store/ui'
import './requests.css'

// AI uses Lucide's message-square-code with the same stroke as the wireframe icons.
const ITEMS: { name: ScreenName; label: string; icon: ReactNode }[] = [
  { name: 'home', label: 'Home', icon: <path d="M4 11l8-7 8 7v9h-5v-6H9v6H4z" /> },
  {
    name: 'claude',
    label: 'AI',
    icon: <path d="M22 17a2 2 0 0 1-2 2H6.828a2 2 0 0 0-1.414.586l-2.202 2.202A.71.71 0 0 1 2 21.286V5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2z M10 8l-3 3 3 3 M14 14l3-3-3-3" />,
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
  const claude = useSlice('claude')
  const waiting = waitingCount(claude.status === 'ok' ? claude.data : undefined)
  return (
    <nav>
      {ITEMS.map((it) => {
        const count = it.name === 'claude' ? waiting : 0
        return (
          <button
            key={it.name}
            type="button"
            data-s={it.name}
            aria-label={it.label}
            aria-description={count ? `${count} waiting` : undefined}
            title={it.label}
            className={screen === it.name ? 'on' : undefined}
            onClick={() => go(it.name)}
          >
            <svg viewBox="0 0 24 24">{it.icon}</svg>
            {count > 0 && <span className="badge">{count}</span>}
          </button>
        )
      })}
    </nav>
  )
}
