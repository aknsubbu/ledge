import { StatusGate } from '../../components/StatusGate'
import { fmtClock } from '../../lib/format'
import { act, useCanAct, useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [3, 0, 3, 1]
export const minSize: [number, number] = [2, 1]

export function Component() {
  const cal = useSlice('calendar')
  const canAct = useCanAct()
  return (
    <StatusGate slice={cal} kind="calendars" label="Up next">
      {(d) => {
        const ev = d.next
        if (!ev) return <div className="m">No more events today</div>
        return (
          <>
            <div className="l">Up next</div>
            <div className="mid">{ev.title}</div>
            <div className="m">{fmtClock(ev.start)}</div>
            {ev.joinUrl && (
              <button
                type="button"
                className="t"
                disabled={!canAct}
                title={canAct ? undefined : 'View-only device'}
                onClick={() => void act('calendar.join', { eventId: ev.id })}
              >
                Join
              </button>
            )}
          </>
        )
      }}
    </StatusGate>
  )
}
