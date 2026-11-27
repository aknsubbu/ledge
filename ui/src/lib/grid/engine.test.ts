import { describe, expect, test } from 'vitest'
import { DEF, dragRect, firstFreeSpot, hit, inside, moveOrSwap, resize, validateLayout, type Rect } from './engine'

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
    expect(firstFreeSpot(DEF, 1, 1)).toEqual([2, 3, 1, 1])
    expect(firstFreeSpot(DEF, 2, 1)).toEqual([2, 3, 2, 1])
  })
  // The plan said (DEF,4,1)->null, but row 3 has x2..x5 free, so a 4x1 fits. Corrected here.
  test('a 4x1 still fits next to the battery; nothing wider or taller does', () => {
    expect(firstFreeSpot(DEF, 4, 1)).toEqual([2, 3, 4, 1])
    expect(firstFreeSpot(DEF, 5, 1)).toBeNull()
    expect(firstFreeSpot(DEF, 1, 2)).toBeNull()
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
    const r = moveOrSwap(DEF, 'weather', [2, 2, 2, 1])
    expect(r).toMatchObject({ ok: true, swappedWith: 'tasks' })
    if (r.ok) {
      expect(r.placed.weather).toEqual([2, 2, 2, 1])
      expect(r.placed.tasks).toEqual([0, 2, 2, 1])
    }
  })
  test('same size but overlapping own origin is taken', () => {
    expect(moveOrSwap(DEF, 'weather', [1, 2, 2, 1])).toEqual({ ok: false, reason: 'taken' })
  })
  test('hitting two widgets is taken', () => {
    expect(moveOrSwap(DEF, 'clock', [3, 0, 3, 2])).toEqual({ ok: false, reason: 'taken' })
  })
  test('free target is a plain move', () => {
    const r = moveOrSwap(DEF, 'battery', [4, 3, 2, 1])
    expect(r.ok && r.placed.battery).toEqual([4, 3, 2, 1])
    expect(r.ok && r.swappedWith).toBeUndefined()
  })
  test('outside the grid', () => {
    expect(moveOrSwap(DEF, 'battery', [5, 3, 2, 1])).toEqual({ ok: false, reason: 'outside' })
  })
  test('does not mutate the input', () => {
    const before = structuredClone(DEF)
    moveOrSwap(DEF, 'weather', [2, 2, 2, 1])
    expect(DEF).toEqual(before)
  })
})

describe('resize', () => {
  test('free growth ok', () => {
    const r = resize(DEF, 'battery', [0, 3, 3, 1])
    expect(r.ok && r.placed.battery).toEqual([0, 3, 3, 1])
  })
  test('never swaps', () => {
    expect(resize(DEF, 'weather', [0, 2, 3, 1])).toEqual({ ok: false, reason: 'taken' })
  })
  test('outside', () => {
    expect(resize(DEF, 'focus', [4, 2, 3, 1])).toEqual({ ok: false, reason: 'outside' })
  })
  test('below minSize', () => {
    expect(resize(DEF, 'battery', [0, 3, 1, 1], [2, 1])).toEqual({ ok: false, reason: 'tooSmall' })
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
