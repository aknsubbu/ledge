import { describe, expect, test } from 'vitest'
import { DEF, dragRect, firstFreeSpot, hit, inside, moveOrSwap, resize, validateLayout, type Placed, type Rect } from './engine'

// A layout with free cells, for the geometry tests (the shipped default fills the grid).
const GEO: Placed = {
  clock: [0, 0, 3, 2],
  next: [3, 0, 3, 1],
  claude: [3, 1, 3, 1],
  weather: [0, 2, 2, 1],
  tasks: [2, 2, 2, 1],
  focus: [4, 2, 2, 1],
  battery: [0, 3, 2, 1],
}

const KNOWN = ['clock', 'next', 'claude', 'weather', 'tasks', 'focus', 'battery', 'system', 'countdown', 'note']

describe('hit', () => {
  test('touching edges do not hit; overlapping rects do', () => {
    expect(hit([0, 0, 2, 2], [2, 0, 1, 1])).toBe(false)
    expect(hit([0, 0, 2, 2], [1, 1, 2, 2])).toBe(true)
  })
})

describe('inside', () => {
  test('grid bounds', () => {
    expect(inside([4, 3, 2, 1])).toBe(true)
    expect(inside([5, 3, 2, 1])).toBe(false)
    expect(inside([0, 0, 6, 4])).toBe(true)
    expect(inside([-1, 0, 1, 1])).toBe(false)
  })
})

describe('firstFreeSpot', () => {
  test('row-major scan like the wireframe spot()', () => {
    expect(firstFreeSpot(GEO, 1, 1)).toEqual([2, 3, 1, 1])
    expect(firstFreeSpot(GEO, 2, 1)).toEqual([2, 3, 2, 1])
  })
  // The plan said (GEO,4,1)->null, but row 3 has x2..x5 free, so a 4x1 fits. Corrected here.
  test('a 4x1 still fits next to the battery; nothing wider or taller does', () => {
    expect(firstFreeSpot(GEO, 4, 1)).toEqual([2, 3, 4, 1])
    expect(firstFreeSpot(GEO, 5, 1)).toBeNull()
    expect(firstFreeSpot(GEO, 1, 2)).toBeNull()
  })
})

describe('dragRect', () => {
  test('wireframe clamps', () => {
    expect(dragRect([3, 0, 3, 1], 5, -4, 'move')).toEqual([3, 0, 3, 1])
    expect(dragRect([0, 3, 2, 1], 9, 9, 'resize')).toEqual([0, 3, 6, 1])
    expect(dragRect([0, 3, 2, 1], -5, 0, 'resize')).toEqual([0, 3, 1, 1])
  })
})

describe('moveOrSwap', () => {
  test('same-size neighbour swaps', () => {
    const r = moveOrSwap(GEO, 'weather', [2, 2, 2, 1])
    expect(r).toMatchObject({ ok: true, swappedWith: 'tasks' })
    if (r.ok) {
      expect(r.placed.weather).toEqual([2, 2, 2, 1])
      expect(r.placed.tasks).toEqual([0, 2, 2, 1])
    }
  })
  test('same size but overlapping own origin is taken', () => {
    expect(moveOrSwap(GEO, 'weather', [1, 2, 2, 1])).toEqual({ ok: false, reason: 'taken' })
  })
  test('hitting two widgets is taken', () => {
    expect(moveOrSwap(GEO, 'clock', [3, 0, 3, 2])).toEqual({ ok: false, reason: 'taken' })
  })
  test('free target is a plain move', () => {
    const r = moveOrSwap(GEO, 'battery', [4, 3, 2, 1])
    expect(r.ok && r.placed.battery).toEqual([4, 3, 2, 1])
    expect(r.ok && r.swappedWith).toBeUndefined()
  })
  test('outside the grid', () => {
    expect(moveOrSwap(GEO, 'battery', [5, 3, 2, 1])).toEqual({ ok: false, reason: 'outside' })
  })
  test('does not mutate the input', () => {
    const before = structuredClone(GEO)
    moveOrSwap(GEO, 'weather', [2, 2, 2, 1])
    expect(GEO).toEqual(before)
  })
})

describe('resize', () => {
  test('free growth ok', () => {
    const r = resize(GEO, 'battery', [0, 3, 3, 1])
    expect(r.ok && r.placed.battery).toEqual([0, 3, 3, 1])
  })
  test('never swaps', () => {
    expect(resize(GEO, 'weather', [0, 2, 3, 1])).toEqual({ ok: false, reason: 'taken' })
  })
  test('outside', () => {
    expect(resize(GEO, 'focus', [4, 2, 3, 1])).toEqual({ ok: false, reason: 'outside' })
  })
  test('below minSize', () => {
    expect(resize(GEO, 'battery', [0, 3, 1, 1], [2, 1])).toEqual({ ok: false, reason: 'tooSmall' })
  })
})

describe('validateLayout', () => {
  test('valid layout passes through', () => {
    expect(validateLayout({ version: 1, placed: DEF }, KNOWN)).toEqual(DEF)
  })
  test.each<[string, unknown]>([
    ['overlap', { version: 1, placed: { clock: [0, 0, 3, 2], next: [2, 0, 3, 1] } }],
    ['out of bounds', { version: 1, placed: { clock: [5, 0, 2, 1] } }],
    ['null', null],
    ['string', 'x'],
    ['placed not an object', { version: 1, placed: [] }],
    ['rect not four integers', { version: 1, placed: { clock: [0, 0, 1.5, 1] } }],
  ])('%s -> DEF', (_n, raw) => {
    expect(validateLayout(raw, KNOWN)).toEqual(DEF)
  })
  test('the user may empty Home', () => {
    expect(validateLayout({ version: 1, placed: {} }, KNOWN)).toEqual({})
  })
  test('a layout that only differs by an unknown key comes out as DEF', () => {
    const placed: Record<string, Rect> = { ...DEF, commute: [5, 3, 1, 1] }
    expect(validateLayout({ version: 1, placed }, KNOWN)).toEqual(DEF)
  })
})

describe('default layout', () => {
  test('default layout fills the grid', () => {
    expect(DEF.system).toEqual([2, 3, 2, 1])
    expect(DEF.countdown).toEqual([4, 3, 2, 1])
    expect(firstFreeSpot(DEF, 1, 1)).toBeNull()
  })
  test('a saved layout is not given the new widgets', () => {
    expect(validateLayout({ version: 1, placed: GEO }, KNOWN)).toEqual(GEO)
  })
})
