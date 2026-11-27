import { StatusGate } from '../../components/StatusGate'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 0, 2, 1]
export const minSize: [number, number] = [1, 1]

// Whole local days from today to an ISO date (YYYY-MM-DD); null when unparseable.
function daysUntil(iso: string): number | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso)
  if (!m) return null
  const target = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
  const t = new Date()
  const today = new Date(t.getFullYear(), t.getMonth(), t.getDate())
  return Math.round((target.getTime() - today.getTime()) / 86_400_000)
}

function dayText(n: number | null): string {
  if (n === null || n < 0) return '—'
  if (n === 0) return 'Today'
  return n === 1 ? '1 day' : `${n} days`
}

export function Component() {
  const settings = useSlice('settings')
  return (
    <StatusGate slice={settings} label="Countdown">
      {(d) => {
        const c = d.countdown
        if (!c) return <div className="mid">—</div>
        return (
          <>
            <div className="l">{c.label}</div>
            <div className="mid">{dayText(daysUntil(c.date))}</div>
          </>
        )
      }}
    </StatusGate>
  )
}
