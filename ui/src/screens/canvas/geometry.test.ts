import { describe, expect, test } from 'vitest'
import { pressureToWidth } from './geometry'
import { SnapshotStack } from './SnapshotStack'

describe('pressureToWidth', () => {
  test('pen pressure maps to 1..5 px, other input is 2.5 px', () => {
    expect(pressureToWidth({ pointerType: 'pen', pressure: 0.5 })).toBe(3)
    expect(pressureToWidth({ pointerType: 'pen', pressure: 0 })).toBe(2.5)
    expect(pressureToWidth({ pointerType: 'mouse', pressure: 0.5 })).toBe(2.5)
    expect(pressureToWidth({ pointerType: 'touch', pressure: 1 })).toBe(2.5)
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
