import { StatusGate } from '../../components/StatusGate'
import { fmtClock } from '../../lib/format'
import { useReminderToggle } from '../../lib/useReminderToggle'
import type { ScreenName } from '../../screens'
import { useCanAct, useSlice } from '../../store/store'
import { sizeOf, type Size } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './tasks.css'

export const defaultRect: Rect = [2, 2, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'day'

const ROWS: Record<Size, number> = { s: 2, m: 3, w: 4, t: 5, l: 5, xl: 10 }

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const reminders = useSlice('reminders')
  const canAct = useCanAct()
  const { isDone, toggle } = useReminderToggle(reminders.data?.today)
  const size = sizeOf(rect)
  const showDone = size === 'l' || size === 'xl'
  return (
    <StatusGate slice={reminders} kind="reminders" label="Tasks" variant="widget">
      {(d) => {
        // Ordered by the server's state, so a row does not jump away under the finger that ticked it.
        const open = d.today.filter((r) => !r.done)
        const rows = (showDone ? [...open, ...d.today.filter((r) => r.done)] : open).slice(0, ROWS[size])
        return (
          <div className="wg wg-tasks" data-size={size}>
            <div className="tk-head">
              <span className="tk-icon" aria-hidden="true">
                ☰
              </span>
              <span className="tk-count">{d.openCount}</span>
              <span className="tk-name">Today</span>
            </div>
            <div className="tk-list">
              {rows.length === 0 && <div className="tk-empty">All done</div>}
              {rows.map((r) => (
                <button
                  key={r.id}
                  type="button"
                  role="checkbox"
                  className="tk-row"
                  aria-checked={isDone(r)}
                  aria-label={r.title}
                  disabled={!canAct}
                  title={canAct ? undefined : 'View-only device'}
                  onClick={() => void toggle(r)}
                >
                  <i className="tk-circle" />
                  <span className="tk-title ell">{r.title}</span>
                  {r.due !== undefined && size !== 's' && size !== 't' && <small>{fmtClock(r.due)}</small>}
                </button>
              ))}
            </div>
          </div>
        )
      }}
    </StatusGate>
  )
}
