import { StatusGate } from '../../components/StatusGate'
import type { CalendarEvent } from '../../contract'
import { fmtClock } from '../../lib/format'
import { useNow } from '../../screens/day/useNow'
import { act, useCanAct, useSlice } from '../../store/store'
import { sizeOf, type Size } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './next.css'

export const defaultRect: Rect = [3, 0, 3, 1]
export const minSize: [number, number] = [2, 1]

const LATER: Record<Size, number> = { s: 0, m: 0, w: 2, t: 3, l: 3, xl: 3 }

function until(sec: number): string {
  const min = Math.round(sec / 60)
  if (min <= 0) return 'now'
  return min < 60 ? `in ${min} min` : `in ${Math.floor(min / 60)}h ${min % 60}m`
}

const Times = ({ e }: { e: CalendarEvent }) => (
  <div className="nx-time">
    <span>{fmtClock(e.start)}</span> – <span>{fmtClock(e.end)}</span>
  </div>
)

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const cal = useSlice('calendar')
  const canAct = useCanAct()
  const now = useNow(30_000)
  const size = sizeOf(rect)
  const today = new Date(now * 1000)
  return (
    <StatusGate slice={cal} kind="calendars" label="Up next" variant="widget">
      {(d) => {
        const ev = d.next
        const later = ev
          ? d.today
              .filter((e) => !e.allDay && e.id !== ev.id && e.start > ev.start)
              .sort((a, b) => a.start - b.start)
              .slice(0, LATER[size])
          : []
        const allDay = d.today.find((e) => e.allDay)
        return (
          <div className="wg wg-next" data-size={size}>
            <div className="nx-date">
              <div className="nx-weekday caps">{today.toLocaleDateString('en-GB', { weekday: 'long' })}</div>
              <div className="nx-day">{today.getDate()}</div>
              {size === 'xl' && allDay && <div className="nx-allday ell">{allDay.title}</div>}
            </div>
            <div className="nx-main">
              {ev ? (
                <>
                  <div className="nx-rel caps">{`Up next · ${until(ev.start - now)}`}</div>
                  <div className="nx-event">
                    <div className="nx-title ell">{ev.title}</div>
                    <Times e={ev} />
                  </div>
                  {ev.joinUrl && (
                    <button
                      type="button"
                      className="nx-join"
                      disabled={!canAct}
                      title={canAct ? undefined : 'View-only device'}
                      onClick={() => void act('calendar.join', { eventId: ev.id })}
                    >
                      Join
                    </button>
                  )}
                </>
              ) : (
                <div className="nx-empty">No more events today</div>
              )}
            </div>
            {later.length > 0 && (
              <div className="nx-later">
                <div className="nx-later-h caps">Later</div>
                {later.map((e) => (
                  <div className="nx-event" key={e.id}>
                    <div className="nx-title ell">{e.title}</div>
                    <Times e={e} />
                  </div>
                ))}
              </div>
            )}
          </div>
        )
      }}
    </StatusGate>
  )
}
