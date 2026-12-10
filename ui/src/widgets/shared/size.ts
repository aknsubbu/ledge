import type { Rect } from '../types'

// 1x1, 2x1, 3+x1, 1x2+, 2x2+, 3+x2+. Layouts follow the grid span, never the frame's shape on screen.
export type Size = 's' | 'm' | 'w' | 't' | 'l' | 'xl'

export function sizeOf([, , w, h]: Rect): Size {
  if (h >= 2) return w >= 3 ? 'xl' : w === 2 ? 'l' : 't'
  return w >= 3 ? 'w' : w === 2 ? 'm' : 's'
}
