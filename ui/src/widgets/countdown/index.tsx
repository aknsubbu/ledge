import { StatusGate } from '../../components/StatusGate'
import { useNow } from '../../screens/day/useNow'
import { useClient, useSlice } from '../../store/store'
import { sizeOf } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './countdown.css'

export const defaultRect: Rect = [4, 3, 2, 1]
export const minSize: [number, number] = [1, 1]

// An ISO date (YYYY-MM-DD) as local midnight; null when unparseable.
function parseDate(iso: string): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso)
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null
}

// Whole local days from today.
function daysUntil(target: Date, now: number): number {
  const t = new Date(now * 1000)
  const today = new Date(t.getFullYear(), t.getMonth(), t.getDate())
  return Math.round((target.getTime() - today.getTime()) / 86_400_000)
}

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const settings = useSlice('settings')
  const paired = useClient().kind === 'lan'
  const now = useNow(60_000)
  const size = sizeOf(rect)
  return (
    <StatusGate slice={settings} label="Countdown" variant="widget">
      {(d) => {
        const c = d.countdown
        if (!c) {
          return (
            <div className="wg wg-countdown" data-size={size}>
              <div className="cd-body">
                <div className="cd-label caps">Countdown</div>
                <div className="cd-n">—</div>
                <div className="cd-unit">{paired ? 'Set in Ledge on Mac' : 'Settings → Countdown'}</div>
              </div>
            </div>
          )
        }
        const date = parseDate(c.date)
        const days = date ? daysUntil(date, now) : null
        return (
          <div className="wg wg-countdown" data-size={size}>
            <div className="cd-body">
              <div className="cd-label caps ell">{c.label}</div>
              {days === null || days < 0 ? (
                <div className="cd-n">—</div>
              ) : days === 0 ? (
                <div className="cd-n today">Today</div>
              ) : (
                <>
                  <div className="cd-n">{days}</div>
                  <div className="cd-unit">{days === 1 ? 'day' : 'days'}</div>
                </>
              )}
            </div>
            {date && size !== 's' && (
              <div className="cd-page">
                <div className="cd-month caps">{date.toLocaleDateString('en-GB', { month: 'short' })}</div>
                <div className="cd-date">{date.getDate()}</div>
                <div className="cd-weekday">{date.toLocaleDateString('en-GB', { weekday: 'short' })}</div>
              </div>
            )}
          </div>
        )
      }}
    </StatusGate>
  )
}
