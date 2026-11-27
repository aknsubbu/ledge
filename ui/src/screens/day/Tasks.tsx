import { useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { act, useCanAct, useSlice } from '../../store/store'

// Today's reminders. A tick flips immediately and rolls back if reminders.toggle fails.
export function Tasks() {
  const rem = useSlice('reminders')
  const canAct = useCanAct()
  const [local, setLocal] = useState<Record<string, boolean>>({})

  const flip = async (id: string, done: boolean) => {
    setLocal((o) => ({ ...o, [id]: done }))
    const res = await act('reminders.toggle', { id, done })
    if (!res.ok) {
      setLocal((o) => {
        const next = { ...o }
        delete next[id]
        return next
      })
    }
  }

  return (
    <div className="w">
      <div className="l">Tasks</div>
      <StatusGate slice={rem} kind="reminders">
        {(d) =>
          d.today.length === 0 ? (
            <div className="m">No tasks today</div>
          ) : (
            d.today.map((t) => {
              const checked = local[t.id] ?? t.done
              return (
                <label key={t.id}>
                  <input
                    type="checkbox"
                    checked={checked}
                    disabled={!canAct}
                    title={canAct ? undefined : 'View-only device'}
                    onChange={() => void flip(t.id, !checked)}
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
