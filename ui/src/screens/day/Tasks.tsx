import { StatusGate } from '../../components/StatusGate'
import { useReminderToggle } from '../../lib/useReminderToggle'
import { useCanAct, useSlice } from '../../store/store'

// Today's reminders.
export function Tasks() {
  const rem = useSlice('reminders')
  const canAct = useCanAct()
  const { isDone, toggle } = useReminderToggle()

  return (
    <div className="w">
      <div className="l">Tasks</div>
      <StatusGate slice={rem} kind="reminders">
        {(d) =>
          d.today.length === 0 ? (
            <div className="m">No tasks today</div>
          ) : (
            d.today.map((t) => {
              const checked = isDone(t)
              return (
                <label key={t.id}>
                  <input
                    type="checkbox"
                    checked={checked}
                    disabled={!canAct}
                    title={canAct ? undefined : 'View-only device'}
                    onChange={() => void toggle(t)}
                  />{' '}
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
