import { useState, type CSSProperties } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { fmtClock } from '../../lib/format'
import { useSlice } from '../../store/store'
import type { CalendarEvent } from '../../contract'
import { dayBlocks, type Block } from './dayLayout'
import { useNow } from './useNow'

const HOUR = 60 // px per hour on the grid
const GUTTER = 56 // px for the hour labels

const dim = (past: boolean): CSSProperties => (past ? { opacity: 0.5 } : {})

function EventBlock({ block, shift, original, past }: { block: Block; shift: number; original: CalendarEvent; past: boolean }) {
  const { top, height, lane, lanes } = block
  return (
    <div
      className="r"
      style={{
        top: top + shift,
        height,
        left: `calc(${GUTTER}px + (100% - ${GUTTER}px) * ${lane / lanes})`,
        width: `calc((100% - ${GUTTER}px) / ${lanes} - 4px)`,
        ...dim(past),
      }}
    >
      <b>{original.title}</b>
      <span>{fmtClock(original.start)}</span>
    </div>
  )
}

// The hour grid with a red line at the current time. It grows to include now.
function Timeline({ events, now }: { events: CalendarEvent[]; now: number }) {
  const midnight = new Date(now * 1000).setHours(0, 0, 0, 0) / 1000
  const nextMidnight = midnight + 86_400
  // An event running over midnight is drawn from or to the edge of today; its label keeps the real time.
  const clipped = events.map((e) => ({
    ...e,
    start: e.start < midnight && e.end > midnight ? midnight : e.start,
    end: e.start < nextMidnight && e.end > nextMidnight ? nextMidnight : e.end,
  }))
  const { startHour, endHour, blocks } = dayBlocks(clipped, HOUR)
  const nowHour = new Date(now * 1000).getHours()
  const from = Math.min(startHour, nowHour)
  const to = Math.max(endHour, nowHour + 1)
  const hours = Array.from({ length: to - from + 1 }, (_, i) => from + i)
  const nowTop = ((now - midnight) / 3600 - from) * HOUR
  return (
    <div className="tl-scroll">
      <div className="tl" style={{ height: (to - from) * HOUR }}>
        {hours.map((h) => (
          <div className="tl-hour" key={h} style={{ top: (h - from) * HOUR }}>
            <span>{`${String(h % 24).padStart(2, '0')}:00`}</span>
          </div>
        ))}
        {blocks.map((b) => {
          const original = events.find((e) => e.id === b.event.id)!
          return <EventBlock key={original.id} block={b} shift={(startHour - from) * HOUR} original={original} past={original.end < now} />
        })}
        <div className="tl-now" style={{ top: nowTop }}>
          <span>{fmtClock(now)}</span>
        </div>
      </div>
    </div>
  )
}

// What a finished day shows instead of blank space.
function Tomorrow({ events }: { events: CalendarEvent[] }) {
  return (
    <div className="sched-next">
      <h3>Tomorrow</h3>
      {events.length === 0 && <div className="m">Nothing tomorrow</div>}
      {events.map((e) => (
        <div className="r" key={e.id}>
          <span>{e.allDay ? 'All day' : fmtClock(e.start)}</span>
          <b>{e.title}</b>
        </div>
      ))}
    </div>
  )
}

// Today as a day view; events that already ended sit behind "Show earlier (N)" and are dimmed when shown.
export function Schedule() {
  const cal = useSlice('calendar')
  const now = useNow()
  const [showEarlier, setShowEarlier] = useState(false)
  const today = new Date(now * 1000)
  const past = cal.status === 'ok' ? (cal.data?.today.filter((e) => e.end < now).length ?? 0) : 0
  return (
    <div className="w tall sched">
      <div className="sched-head">
        <div>
          <div className="sched-weekday">{today.toLocaleDateString('en-GB', { weekday: 'long' })}</div>
          <div className="sched-date">{today.toLocaleDateString('en-GB', { day: 'numeric', month: 'long' })}</div>
        </div>
        {past > 0 && (
          <button type="button" className="t" onClick={() => setShowEarlier((v) => !v)}>
            {showEarlier ? 'Hide earlier' : `Show earlier (${past})`}
          </button>
        )}
      </div>
      <StatusGate slice={cal} kind="calendars">
        {(d) => {
          const events = [...d.today].sort((a, b) => a.start - b.start)
          const visible = events.filter((e) => showEarlier || e.end >= now)
          const allDay = visible.filter((e) => e.allDay)
          const timed = visible.filter((e) => !e.allDay)
          return (
            <>
              {allDay.length > 0 && (
                <div className="sched-allday">
                  {allDay.map((e) => (
                    <div className="r" key={e.id} style={dim(e.end < now)}>
                      <span>All day</span>
                      <b>{e.title}</b>
                    </div>
                  ))}
                </div>
              )}
              {events.length === 0 && <div className="m sched-empty">No events today</div>}
              {events.length > 0 && visible.length === 0 && <div className="m sched-empty">No more events today</div>}
              {timed.length > 0 && <Timeline events={timed} now={now} />}
              {timed.length === 0 && d.tomorrow && <Tomorrow events={d.tomorrow} />}
            </>
          )
        }}
      </StatusGate>
    </div>
  )
}
