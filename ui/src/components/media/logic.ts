// Pure helpers for the media mini-player and sheet.

// Playing: the slice's elapsed is the position at updatedAt, so advance it to now (clamped to duration).
export function interpolateElapsed(
  m: { state: string; elapsed?: number; duration?: number },
  updatedAt: number,
  nowSec: number,
): number | undefined {
  if (m.elapsed === undefined) return undefined
  if (m.state !== 'playing') return m.elapsed
  const advanced = m.elapsed + (nowSec - updatedAt)
  return m.duration !== undefined ? Math.min(m.duration, advanced) : advanced
}

// Mini bar opens on a tap or an upward swipe; the sheet closes on a drag down past 40 px.
export function classifyGesture(kind: 'mini' | 'sheet', dy: number): 'open' | 'close' | 'none' {
  if (kind === 'mini') return dy < 10 ? 'open' : 'none'
  return dy > 40 ? 'close' : 'none'
}
