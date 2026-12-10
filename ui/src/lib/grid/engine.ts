// Pure 6x4 grid maths for Home (no DOM). Rects are [col, row, colSpan, rowSpan].
export type Rect = [number, number, number, number]
export type Placed = Record<string, Rect>

export const COLS = 6
export const ROWS = 4

// Default layout; keys are the wireframe's own widget keys (the UI owns widget ids, not the contract).
export const DEF: Placed = {
  clock: [0, 0, 3, 2],
  next: [3, 0, 3, 1],
  claude: [3, 1, 3, 1],
  weather: [0, 2, 2, 1],
  tasks: [2, 2, 2, 1],
  focus: [4, 2, 2, 1],
  battery: [0, 3, 2, 1],
  system: [2, 3, 2, 1],
  countdown: [4, 3, 2, 1],
}

export const hit = (a: Rect, b: Rect): boolean =>
  a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]

export const inside = (r: Rect, cols = COLS, rows = ROWS): boolean =>
  r[0] >= 0 && r[1] >= 0 && r[2] >= 1 && r[3] >= 1 && r[0] + r[2] <= cols && r[1] + r[3] <= rows

const hitters = (placed: Placed, r: Rect, except?: string): string[] =>
  Object.keys(placed).filter((k) => k !== except && hit(r, placed[k]!))

// Row-major scan, like the wireframe spot().
export function firstFreeSpot(placed: Placed, w: number, h: number): Rect | null {
  for (let y = 0; y < ROWS; y++)
    for (let x = 0; x < COLS; x++) {
      const r: Rect = [x, y, w, h]
      if (inside(r) && hitters(placed, r).length === 0) return r
    }
  return null
}

const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v))

export function dragRect(start: Rect, dCols: number, dRows: number, mode: 'move' | 'resize', cols = COLS, rows = ROWS): Rect {
  const [x, y, w, h] = start
  if (mode === 'resize') return [x, y, clamp(w + dCols, 1, cols - x), clamp(h + dRows, 1, rows - y)]
  return [clamp(x + dCols, 0, cols - w), clamp(y + dRows, 0, rows - h), w, h]
}

export type MoveResult =
  | { ok: true; placed: Placed; swappedWith?: string }
  | { ok: false; reason: 'taken' | 'outside' }

// Valid if it overlaps nothing, or overlaps exactly one other widget of identical size without
// touching its own origin; that widget then takes the origin rect.
export function moveOrSwap(placed: Placed, key: string, next: Rect): MoveResult {
  const origin = placed[key]!
  if (!inside(next)) return { ok: false, reason: 'outside' }
  const over = hitters(placed, next, key)
  if (over.length === 0) return { ok: true, placed: { ...placed, [key]: next } }
  const other = over[0]!
  const o = placed[other]!
  if (over.length === 1 && o[2] === origin[2] && o[3] === origin[3] && !hit(next, origin))
    return { ok: true, placed: { ...placed, [key]: next, [other]: origin }, swappedWith: other }
  return { ok: false, reason: 'taken' }
}

export type ResizeResult = { ok: true; placed: Placed } | { ok: false; reason: 'taken' | 'outside' | 'tooSmall' }

export function resize(placed: Placed, key: string, next: Rect, min: [number, number] = [1, 1]): ResizeResult {
  if (!inside(next)) return { ok: false, reason: 'outside' }
  if (next[2] < min[0] || next[3] < min[1]) return { ok: false, reason: 'tooSmall' }
  if (hitters(placed, next, key).length) return { ok: false, reason: 'taken' }
  return { ok: true, placed: { ...placed, [key]: next } }
}

const isRect = (v: unknown): v is Rect => Array.isArray(v) && v.length === 4 && v.every(Number.isInteger)

// Turns a stored layout slice value into a renderable Placed.
//  - not an object / bad rect / overlap / out of bounds among known widgets -> DEF
//  - unknown widget ids are ignored (the UI owns ids; the server stores whatever it is given)
//  - if ids were ignored (a layout from a foreign id scheme), default widgets it lacks are appended
//    at their default spot, else the first free spot of that size, else left on the shelf.
//    A layout with only known ids is the user's own choice and is returned as is (it may be empty).
export function validateLayout(raw: unknown, knownKeys: string[]): Placed {
  const fallback = (): Placed => Object.fromEntries(Object.entries(DEF).filter(([k]) => knownKeys.includes(k)))
  const stored = (raw as { placed?: unknown } | null)?.placed
  if (typeof stored !== 'object' || stored === null || Array.isArray(stored)) return fallback()

  const placed: Placed = {}
  let ignored = false
  for (const [k, v] of Object.entries(stored)) {
    if (!knownKeys.includes(k)) {
      ignored = true
      continue
    }
    if (!isRect(v) || !inside(v)) return fallback()
    placed[k] = v
  }
  const keys = Object.keys(placed)
  for (let i = 0; i < keys.length; i++)
    for (let j = i + 1; j < keys.length; j++) if (hit(placed[keys[i]!]!, placed[keys[j]!]!)) return fallback()

  if (ignored) {
    for (const [k, def] of Object.entries(DEF)) {
      if (!knownKeys.includes(k) || k in placed) continue
      const spot = hitters(placed, def).length === 0 ? def : firstFreeSpot(placed, def[2], def[3])
      if (spot) placed[k] = [...spot]
    }
  }
  return placed
}
