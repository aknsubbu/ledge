export const INKS = [
  { name: 'Black', color: '#000000' },
  { name: 'White', color: '#ffffff' },
  { name: 'Red', color: '#ff3b30' },
  { name: 'Orange', color: '#ff9500' },
  { name: 'Green', color: '#34c759' },
  { name: 'Blue', color: '#007aff' },
] as const

const KEY = 'ledge.canvas.ink'

// Storage can be blocked; the colour then lasts until the page reloads.
export function rememberedInk(): string {
  try {
    const stored = localStorage.getItem(KEY)
    return INKS.find((i) => i.color === stored)?.color ?? INKS[0].color
  } catch {
    return INKS[0].color
  }
}

export function rememberInk(color: string): void {
  try {
    localStorage.setItem(KEY, color)
  } catch {
    // Not remembered; nothing else depends on it.
  }
}
