const DASH = '—'

// Contract mem.pressure -> wireframe wording.
export function pressureLabel(p?: 'normal' | 'warn' | 'critical' | null): string {
  if (p === 'normal') return 'normal'
  if (p === 'warn') return 'medium'
  if (p === 'critical') return 'high'
  return DASH
}

// Download bar: 100 MB/s fills the bar.
export function netBarPct(downBps: number): number {
  return Math.min(100, (downBps / (100 * 1024 * 1024)) * 100)
}

// First press shows "Quit"; after 3 s of the first press the label becomes "Force" (times in ms).
export function quitLabel(clickedAt: number | null, now: number): string {
  if (clickedAt === null) return 'Quit'
  return now - clickedAt >= 3000 ? 'Force' : 'Quit'
}
