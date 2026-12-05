import { afterEach, expect, test, vi } from 'vitest'
import { onResume } from './resume'

afterEach(() => vi.useRealTimers())

test('ignores hidden pages, debounces visible, pageshow and online, and cleans up', () => {
  vi.useFakeTimers()
  const doc = document.implementation.createHTMLDocument()
  let state: DocumentVisibilityState = 'hidden'
  Object.defineProperty(doc, 'visibilityState', { get: () => state })
  const notify = vi.fn()
  const unlisten = onResume(notify, { doc })

  doc.dispatchEvent(new Event('visibilitychange'))
  vi.advanceTimersByTime(300)
  expect(notify).not.toHaveBeenCalled()

  state = 'visible'
  doc.dispatchEvent(new Event('visibilitychange'))
  vi.advanceTimersByTime(50)
  window.dispatchEvent(new Event('pageshow'))
  vi.advanceTimersByTime(50)
  window.dispatchEvent(new Event('online'))
  vi.advanceTimersByTime(299)
  expect(notify).not.toHaveBeenCalled()
  vi.advanceTimersByTime(1)
  expect(notify).toHaveBeenCalledOnce()

  window.dispatchEvent(new Event('online'))
  unlisten()
  vi.advanceTimersByTime(300)
  window.dispatchEvent(new Event('pageshow'))
  vi.advanceTimersByTime(300)
  expect(notify).toHaveBeenCalledOnce()
})
