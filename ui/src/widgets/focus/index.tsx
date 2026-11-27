import { useEffect, useState } from 'react'
import { FOCUS_KEY } from '../../lib/keys'
import type { ScreenName } from '../../screens'
import type { Rect } from '../types'

export const defaultRect: Rect = [4, 2, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'day'

const IDLE_SEC = 1500

type Stored = { status?: string; endsAt?: number | null; remainingSec?: number | null }

// Reads the Day screen's persisted timer; null when nothing is running or paused.
function remainingSec(now: number): number | null {
  try {
    const s = JSON.parse(localStorage.getItem(FOCUS_KEY) ?? 'null') as Stored | null
    if (!s) return null
    if (s.status === 'running' && typeof s.endsAt === 'number') return Math.max(0, Math.ceil((s.endsAt - now) / 1000))
    if (s.status === 'paused' && typeof s.remainingSec === 'number') return s.remainingSec
    return null
  } catch {
    return null
  }
}

const pad = (n: number) => String(n).padStart(2, '0')

export function Component() {
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const tick = setInterval(() => setNow(Date.now()), 1000)
    const onStorage = (e: StorageEvent) => {
      if (e.key === FOCUS_KEY || e.key === null) setNow(Date.now())
    }
    window.addEventListener('storage', onStorage)
    return () => {
      clearInterval(tick)
      window.removeEventListener('storage', onStorage)
    }
  }, [])
  const left = remainingSec(now)
  const shown = left ?? IDLE_SEC
  return (
    <>
      <div className="l">Focus</div>
      <div className="mid">{`${pad(Math.floor(shown / 60))}:${pad(shown % 60)}`}</div>
      <div className="m">{left === null ? 'tap to start' : 'remaining'}</div>
    </>
  )
}
