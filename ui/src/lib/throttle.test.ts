import { afterEach, expect, test, vi } from 'vitest'
import { debounce, throttle } from './throttle'

afterEach(() => vi.useRealTimers())

test('throttle: leading call immediate, trailing carries last args', () => {
  vi.useFakeTimers()
  const fn = vi.fn<(n: number) => void>()
  const t = throttle(fn, 100)
  t(1)
  t(2)
  t(3)
  expect(fn).toHaveBeenCalledTimes(1)
  expect(fn).toHaveBeenLastCalledWith(1)
  vi.advanceTimersByTime(100)
  expect(fn).toHaveBeenCalledTimes(2)
  expect(fn).toHaveBeenLastCalledWith(3)
})

test('throttle: flush runs the pending trailing call now; cancel drops it', () => {
  vi.useFakeTimers()
  const fn = vi.fn<(n: number) => void>()
  const t = throttle(fn, 100)
  t(1)
  t(2)
  t.flush()
  expect(fn).toHaveBeenLastCalledWith(2)
  expect(fn).toHaveBeenCalledTimes(2)
  t(3)
  t(4)
  t.cancel()
  vi.advanceTimersByTime(500)
  expect(fn).toHaveBeenCalledTimes(2)
})

test('debounce fires once after the quiet period with the last args', () => {
  vi.useFakeTimers()
  const fn = vi.fn<(n: number) => void>()
  const d = debounce(fn, 100)
  d(1)
  d(2)
  vi.advanceTimersByTime(99)
  expect(fn).not.toHaveBeenCalled()
  vi.advanceTimersByTime(1)
  expect(fn).toHaveBeenCalledTimes(1)
  expect(fn).toHaveBeenLastCalledWith(2)
})
