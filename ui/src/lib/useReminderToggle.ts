import { useEffect, useState } from 'react'
import type { ReminderItem } from '../contract'
import { act } from '../store/store'

// A tick shows immediately and rolls back if reminders.toggle fails. `items` is the server's list:
// once it agrees with a tick, the local copy is dropped so later changes made elsewhere show.
export function useReminderToggle(items: ReminderItem[] | undefined) {
  const [local, setLocal] = useState<Record<string, boolean>>({})
  useEffect(() => {
    setLocal((o) => {
      const confirmed = (items ?? []).filter((r) => o[r.id] === r.done)
      if (confirmed.length === 0) return o
      const next = { ...o }
      for (const r of confirmed) delete next[r.id]
      return next
    })
  }, [items])
  const isDone = (r: ReminderItem) => local[r.id] ?? r.done
  const toggle = async (r: ReminderItem) => {
    const done = !isDone(r)
    setLocal((o) => ({ ...o, [r.id]: done }))
    const res = await act('reminders.toggle', { id: r.id, done })
    if (!res.ok) {
      setLocal((o) => {
        const next = { ...o }
        delete next[r.id]
        return next
      })
    }
  }
  return { isDone, toggle }
}
