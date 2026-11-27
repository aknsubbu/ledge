import { expect, test } from 'vitest'
import { fitScale } from './fit'

test('fitScale', () => {
  expect(fitScale(1152, 792)).toBe(1)
  expect(fitScale(576, 792)).toBe(0.5)
  expect(fitScale(1152, 396)).toBe(0.5)
  expect(fitScale(3000, 2000)).toBe(1.5)
  expect(fitScale(1000, 2000)).toBe(1000 / 1152)
})
