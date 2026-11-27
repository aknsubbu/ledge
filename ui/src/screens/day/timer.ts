import type { TimerSlice } from '../../contract'

// Seconds left on the server-side timer. null when the data cannot say, so a missing value never shows as zero.
export function remainingFrom(t: TimerSlice | undefined, nowSec: number): number | null {
  if (!t) return null
  switch (t.state) {
    case 'idle':
      return t.durationSec
    case 'running':
      return t.endsAt === undefined ? null : Math.max(0, Math.ceil(t.endsAt - nowSec))
    case 'paused':
      return t.pausedRemainingSec ?? null
    case 'done':
      return 0
  }
}

const pad = (n: number) => String(n).padStart(2, '0')

export function fmtTimer(sec?: number | null): string {
  if (sec === undefined || sec === null) return '—'
  const s = Math.max(0, Math.floor(sec))
  return `${pad(Math.floor(s / 60))}:${pad(s % 60)}`
}
