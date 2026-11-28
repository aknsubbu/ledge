import { describe, expect, it } from 'vitest'
import { classifyGesture, interpolateElapsed } from './logic'

describe('interpolateElapsed', () => {
  it('advances while playing from updatedAt to now', () => {
    expect(interpolateElapsed({ state: 'playing', elapsed: 84, duration: 480 }, 1000, 1010)).toBe(94)
  })
  it('stays frozen while paused', () => {
    expect(interpolateElapsed({ state: 'paused', elapsed: 84, duration: 480 }, 1000, 1010)).toBe(84)
  })
  it('clamps to duration while playing', () => {
    expect(interpolateElapsed({ state: 'playing', elapsed: 470, duration: 480 }, 1000, 1100)).toBe(480)
  })
  it('is undefined when elapsed is undefined', () => {
    expect(interpolateElapsed({ state: 'playing' }, 1000, 1010)).toBeUndefined()
  })
})

describe('classifyGesture', () => {
  it('mini: small or upward movement opens', () => {
    expect(classifyGesture('mini', -30)).toBe('open')
    expect(classifyGesture('mini', 5)).toBe('open')
    expect(classifyGesture('mini', 10)).toBe('none')
    expect(classifyGesture('mini', 40)).toBe('none')
  })
  it('sheet: dragging down more than 40 closes', () => {
    expect(classifyGesture('sheet', 41)).toBe('close')
    expect(classifyGesture('sheet', 40)).toBe('none')
    expect(classifyGesture('sheet', -50)).toBe('none')
  })
})
