import { expect, test, vi } from 'vitest'
import { acquireWakeLock, isVideoFallbackEnabled, releaseWakeLock, setVideoFallbackEnabled } from './wakeLock'

function fakeWakeLock() {
  const doc = document.implementation.createHTMLDocument()
  let visibility: DocumentVisibilityState = 'visible'
  Object.defineProperty(doc, 'visibilityState', { get: () => visibility })
  const sentinel = Object.assign(new EventTarget(), {
    released: false,
    release: vi.fn(async () => {
      sentinel.released = true
      sentinel.dispatchEvent(new Event('release'))
    }),
  })
  const request = vi.fn(async () => sentinel)
  const nav = { wakeLock: { request } } as unknown as Navigator
  return { doc, nav, request, sentinel, setVisibility(state: DocumentVisibilityState) {
    visibility = state
    doc.dispatchEvent(new Event('visibilitychange'))
  } }
}

test('requests a single native screen lock for concurrent callers', async () => {
  const { doc, nav, request, sentinel } = fakeWakeLock()
  expect(await Promise.all([acquireWakeLock({ doc, nav }), acquireWakeLock({ doc, nav })]))
    .toEqual(['wakelock', 'wakelock'])
  expect(request).toHaveBeenCalledExactlyOnceWith('screen')
  await releaseWakeLock(doc)
  expect(sentinel.release).toHaveBeenCalledOnce()
})

test('reacquires after a browser release when the page becomes visible', async () => {
  const { doc, nav, request, sentinel, setVisibility } = fakeWakeLock()
  await acquireWakeLock({ doc, nav })
  setVisibility('hidden')
  await sentinel.release()
  expect(request).toHaveBeenCalledOnce()
  setVisibility('visible')
  expect(request).toHaveBeenCalledTimes(2)
  await releaseWakeLock(doc)
})

test('manual release stops automatic reacquisition', async () => {
  const { doc, nav, request, setVisibility } = fakeWakeLock()
  await acquireWakeLock({ doc, nav })
  await releaseWakeLock(doc)
  setVisibility('hidden')
  setVisibility('visible')
  expect(request).toHaveBeenCalledOnce()
})

test('unavailable or rejected Wake Lock does not report unsupported playback as active', async () => {
  const { doc, nav, request } = fakeWakeLock()
  request.mockRejectedValueOnce(new DOMException('Permission denied', 'NotAllowedError'))
  expect(await acquireWakeLock({ doc, nav })).toBe('unavailable')
  expect(await acquireWakeLock({ doc, nav: {} as Navigator })).toBe('unavailable')
})

test('the local video preference defaults to enabled and survives subsequent reads', () => {
  localStorage.removeItem('ledge.keepawake.video')
  expect(isVideoFallbackEnabled(localStorage)).toBe(true)
  setVideoFallbackEnabled(false, localStorage)
  expect(isVideoFallbackEnabled(localStorage)).toBe(false)
  localStorage.removeItem('ledge.keepawake.video')
})
