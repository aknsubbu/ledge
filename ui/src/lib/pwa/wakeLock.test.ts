import { afterEach, expect, test, vi } from 'vitest'
import { acquireWakeLock, isKeepAwakeEnabled, releaseWakeLock, setKeepAwakeEnabled, wakeStatus } from './wakeLock'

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

afterEach(() => {
  vi.restoreAllMocks()
  localStorage.removeItem('ledge.keepawake.video')
  localStorage.removeItem('ledge.keepawake')
})

test('an old video opt-in cannot start playback on HTTP, including on taps and resume', async () => {
  const { doc, setVisibility } = fakeWakeLock()
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  localStorage.setItem('ledge.keepawake.video', 'true')
  expect(await acquireWakeLock({ doc, nav: {} as Navigator })).toBe('unavailable')
  setVisibility('hidden')
  setVisibility('visible')
  doc.dispatchEvent(new Event('click'))
  expect(wakeStatus(doc)).toBe('off')
  expect(doc.querySelector('audio, video')).toBeNull()
  expect(play).not.toHaveBeenCalled()
})

test('a denied request does not claim audio or retry on unrelated taps', async () => {
  const { doc, nav, request } = fakeWakeLock()
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  request.mockRejectedValueOnce(new DOMException('Permission denied', 'NotAllowedError'))
  expect(await acquireWakeLock({ doc, nav })).toBe('unavailable')
  expect(wakeStatus(doc)).toBe('unavailable')
  doc.dispatchEvent(new Event('click'))
  expect(request).toHaveBeenCalledOnce()
  expect(await acquireWakeLock({ doc, nav })).toBe('wakelock')
  expect(play).not.toHaveBeenCalled()
  expect(doc.querySelector('audio, video')).toBeNull()
  await releaseWakeLock(doc)
})

test('requests another lock after a foreground release, and releases a late result after switch-off', async () => {
  const { doc, nav, request, sentinel } = fakeWakeLock()
  const replacement = fakeWakeLock().sentinel
  await acquireWakeLock({ doc, nav })
  let resolve!: (lock: typeof replacement) => void
  const pending = new Promise<typeof replacement>((done) => { resolve = done })
  request.mockReturnValueOnce(pending)
  await sentinel.release()
  expect(request).toHaveBeenCalledTimes(2)
  await releaseWakeLock(doc)
  resolve(replacement)
  await pending
  expect(replacement.release).toHaveBeenCalledOnce()
  expect(wakeStatus(doc)).toBe('off')
})

test('preserves a previous opt-out until the native switch is turned on', async () => {
  const { doc, nav, request } = fakeWakeLock()
  localStorage.setItem('ledge.keepawake.video', 'false')
  expect(isKeepAwakeEnabled()).toBe(false)
  expect(await acquireWakeLock({ doc, nav })).toBe('unavailable')
  expect(request).not.toHaveBeenCalled()
  setKeepAwakeEnabled(true)
  expect(isKeepAwakeEnabled()).toBe(true)
  expect(await acquireWakeLock({ doc, nav })).toBe('wakelock')
  await releaseWakeLock(doc)
  setKeepAwakeEnabled(false)
  expect(isKeepAwakeEnabled()).toBe(false)
})
