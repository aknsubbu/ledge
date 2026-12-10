import { useState } from 'react'
import type { ReminderItem } from '../contract'
import { act } from '../store/store'

// A tick shows immediately and rolls back if reminders.toggle fails.
export function useReminderToggle() {
  const [local, setLocal] = useState<Record<string, boolean>>({})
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
