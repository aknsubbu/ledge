import { expect, test } from 'vitest'
import { fitScale, stageSize } from './fit'

test('fitScale', () => {
  expect(fitScale(1152, 792)).toBe(1)
  expect(fitScale(576, 792)).toBe(0.5)
  expect(fitScale(1152, 396)).toBe(0.5)
  expect(fitScale(3000, 2000)).toBe(1.5)
  expect(fitScale(1000, 2000)).toBe(1000 / 1152)
})

test('stageSize fills the window and never drops below the 1152x792 design', () => {
  for (const [w, h] of [[1152, 792], [700, 900], [1600, 700], [3000, 2000]] as const) {
    const s = stageSize(w, h)
    expect(s.width * s.scale).toBeCloseTo(w)
    expect(s.height * s.scale).toBeCloseTo(h)
    expect(s.width).toBeGreaterThanOrEqual(1151.999)
    expect(s.height).toBeGreaterThanOrEqual(791.999)
  }
})

test('stageSize survives a zero-sized viewport', () => {
  expect(stageSize(0, 0)).toEqual({ scale: 1, width: 1152, height: 792 })
})
