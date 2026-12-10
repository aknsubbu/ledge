import { StatusGate } from '../../components/StatusGate'
import { useReminderToggle } from '../../lib/useReminderToggle'
import { useCanAct, useSlice } from '../../store/store'

// Today's reminders.
export function Tasks() {
  const rem = useSlice('reminders')
  const canAct = useCanAct()
  const { isDone, toggle } = useReminderToggle(rem.data?.today)

  return (
    <div className="w rem">
      <div className="rem-head">
        <div className="l">Tasks</div>
        {rem.status === 'ok' && rem.data && <span className="rem-count">{rem.data.today.filter((t) => !isDone(t)).length}</span>}
      </div>
      <StatusGate slice={rem} kind="reminders">
        {(d) =>
          d.today.length === 0 ? (
            <div className="m">No tasks today</div>
          ) : (
            d.today.map((t) => {
              const checked = isDone(t)
              return (
                <label key={t.id} className={checked ? 'done' : undefined}>
                  <input
                    type="checkbox"
                    checked={checked}
                    disabled={!canAct}
                    title={canAct ? undefined : 'View-only device'}
                    onChange={() => void toggle(t)}
                  />
                  {t.title}
                </label>
              )
            })
          )
        }
      </StatusGate>
    </div>
  )
}
