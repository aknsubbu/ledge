import { useEffect, useState } from 'react'
import type { MediaSlice } from '../../contract'

export type Control = 'toggle' | 'next' | 'prev' | 'shuffle' | 'repeat'

export const artUrl = (rev: string) => `/api/assets/artwork/${rev}`

// Missing time is "—", never 0:00.
export const fmtTime = (sec: number | undefined) =>
  sec === undefined ? '—' : `${Math.floor(sec / 60)}:${String(Math.floor(sec % 60)).padStart(2, '0')}`

// Stopped with no title: nothing to control ("No supported player").
export const noPlayer = (m: MediaSlice) => m.state === 'stopped' && !m.title

export function controlDisabled(m: MediaSlice, canAct: boolean, key: Control): boolean {
  if (!canAct || noPlayer(m)) return true
  if (key === 'prev' || key === 'next' || key === 'shuffle' || key === 'repeat') return m.can?.[key] === false
  return false
}

// Wall-clock seconds, refreshed every `ms` while enabled (media elapsed is interpolated from it).
export function useNowSec(enabled: boolean, ms = 250): number {
  const [now, setNow] = useState(() => Date.now() / 1000)
  useEffect(() => {
    if (!enabled) return
    setNow(Date.now() / 1000)
    const t = setInterval(() => setNow(Date.now() / 1000), ms)
    return () => clearInterval(t)
  }, [enabled, ms])
  return now
}
