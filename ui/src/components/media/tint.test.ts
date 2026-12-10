import { expect, test } from 'vitest'
import { tintFrom } from './tint'

const channels = (css: string) => css.match(/\d+/g)!.map(Number)

test('no opaque pixels means no tint', () => {
  expect(tintFrom(new Uint8ClampedArray(16))).toBeNull()
  expect(tintFrom(new Uint8ClampedArray(0))).toBeNull()
})

test('white art is darkened', () => {
  const [top, bottom] = tintFrom(new Uint8ClampedArray(16).fill(255))!
  expect(channels(top)[0]).toBeLessThanOrEqual(130)
  expect(channels(bottom)[0]).toBeLessThanOrEqual(130)
})

test('the top colour comes from the top of the art and the bottom from the bottom', () => {
  const red = [100, 0, 0, 255]
  const blue = [0, 0, 80, 255]
  const [top, bottom] = tintFrom(new Uint8ClampedArray([...red, ...red, ...blue, ...blue]))!
  expect(top).toBe('rgb(100, 0, 0)')
  expect(bottom).toBe('rgb(0, 0, 80)')
})
