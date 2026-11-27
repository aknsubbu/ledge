export type Rect = { x: number; y: number; w: number; h: number }

// Vertical slider: bottom of the track is 0, top is 1. Rounded to 0.01 and clamped.
export function valueFromPointer(clientY: number, rect: { top: number; height: number }): number {
  if (rect.height <= 0) return 0
  const raw = (rect.top + rect.height - clientY) / rect.height
  const clamped = Math.min(1, Math.max(0, raw))
  return Math.round(clamped * 100) / 100
}

// Window rect (screen points) to CSS percentages of the screen box.
export function rectToStyle(
  w: Rect,
  screen: { w: number; h: number },
): { left: string; top: string; width: string; height: string } {
  return {
    left: `${(w.x * 100) / screen.w}%`,
    top: `${(w.y * 100) / screen.h}%`,
    width: `${(w.w * 100) / screen.w}%`,
    height: `${(w.h * 100) / screen.h}%`,
  }
}

// Wireframe snap presets (data-r / 100).
export const SNAPS: { label: 'Left' | 'Right' | 'Top' | 'Bottom' | 'Full'; rect: Rect }[] = [
  { label: 'Left', rect: { x: 0, y: 0, w: 0.5, h: 1 } },
  { label: 'Right', rect: { x: 0.5, y: 0, w: 0.5, h: 1 } },
  { label: 'Top', rect: { x: 0, y: 0, w: 1, h: 0.5 } },
  { label: 'Bottom', rect: { x: 0, y: 0.5, w: 1, h: 0.5 } },
  { label: 'Full', rect: { x: 0, y: 0, w: 1, h: 1 } },
]

// The settings slice carries bundle ids only; the label is the last dotted segment.
export function appLabel(bundleId: string): string {
  return bundleId.split('.').pop() || bundleId
}
