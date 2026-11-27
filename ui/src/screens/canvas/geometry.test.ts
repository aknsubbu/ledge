import { describe, expect, test } from 'vitest'
import { fitImage, pressureToWidth } from './geometry'
import { SnapshotStack } from './SnapshotStack'

describe('pressureToWidth', () => {
  test('pen pressure maps to 1..5 px, other input is 2.5 px', () => {
    expect(pressureToWidth({ pointerType: 'pen', pressure: 0.5 })).toBe(3)
    expect(pressureToWidth({ pointerType: 'pen', pressure: 0 })).toBe(2.5)
    expect(pressureToWidth({ pointerType: 'mouse', pressure: 0.5 })).toBe(2.5)
    expect(pressureToWidth({ pointerType: 'touch', pressure: 1 })).toBe(2.5)
  })
})

describe('fitImage', () => {
  test('wide image is letterboxed vertically', () => {
    expect(fitImage(2000, 1000, 1004, 570)).toEqual({ x: 0, y: 34, w: 1004, h: 502 })
  })
  test('tall image is pillarboxed and centred', () => {
    const r = fitImage(500, 1000, 1004, 570)
    expect(r.h).toBe(570)
    expect(r.x).toBeCloseTo((1004 - 285) / 2, 5)
    expect(r.y).toBe(0)
  })
})

describe('SnapshotStack', () => {
  test('keeps at most 20 and pops the last pushed', () => {
    const s = new SnapshotStack<number>()
    for (let i = 1; i <= 25; i++) s.push(i)
    expect(s.size).toBe(20)
    expect(s.pop()).toBe(25)
  })
  test('pop on empty returns undefined', () => {
    expect(new SnapshotStack<number>().pop()).toBeUndefined()
  })
})
