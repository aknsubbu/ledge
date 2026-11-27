import { useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { fmtClock } from '../../lib/format'
import { useSlice } from '../../store/store'
import type { CalendarEvent } from '../../contract'
import { useNow } from './useNow'

function Row({ e, past }: { e: CalendarEvent; past: boolean }) {
  return (
    <div className="r" style={past ? { opacity: 0.5 } : undefined}>
      <span>{e.allDay ? 'All day' : fmtClock(e.start)}</span>
      <span className="m">{e.title}</span>
    </div>
  )
}

// Today's events in start order; events that already ended sit behind "Show earlier (N)" and are dimmed when shown.
export function Schedule() {
  const cal = useSlice('calendar')
  const now = useNow()
  const [showEarlier, setShowEarlier] = useState(false)
  return (
    <div className="w tall">
      <div className="l">Schedule</div>
      <StatusGate slice={cal} kind="calendars">
        {(d) => {
          const events = [...d.today].sort((a, b) => a.start - b.start)
          const past = events.filter((e) => e.end < now).length
          return (
            <>
              {past > 0 && (
                <button type="button" className="t" onClick={() => setShowEarlier((v) => !v)}>
                  {showEarlier ? 'Hide earlier' : `Show earlier (${past})`}
                </button>
              )}
              {events.length === 0 && <div className="m">No events today</div>}
              {events
                .filter((e) => showEarlier || e.end >= now)
                .map((e) => (
                  <Row key={e.id} e={e} past={e.end < now} />
                ))}
            </>
          )
        }}
      </StatusGate>
    </div>
  )
}
