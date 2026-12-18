import { afterEach, expect, test, vi } from 'vitest'
import { acquireWakeLock, isVideoFallbackEnabled, releaseWakeLock, setVideoFallbackEnabled, wakeStatus } from './wakeLock'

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
})

function mockVideo() {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  const pause = vi.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {})
  return { play, pause }
}

test('HTTP starts a single inline clip in the tap and rewinds without native looping', async () => {
  const { doc } = fakeWakeLock()
  const { play, pause } = mockVideo()
  const env = { doc, nav: {} as Navigator }
  const first = acquireWakeLock(env)
  expect(play).toHaveBeenCalledOnce()
  expect(await Promise.all([first, acquireWakeLock(env)])).toEqual(['video', 'video'])
  expect(doc.querySelectorAll('video')).toHaveLength(1)
  const video = doc.querySelector('video')!
  expect(video.playsInline).toBe(true)
  expect(video.muted).toBe(false)
  expect(video.loop).toBe(false)
  expect(video.src).toMatch(/^data:video\/mp4/)
  Object.defineProperty(video, 'duration', { value: 12 })
  video.currentTime = 11
  video.dispatchEvent(new Event('timeupdate'))
  expect(video.currentTime).toBe(0)
  await releaseWakeLock(doc)
  expect(pause).toHaveBeenCalledOnce()
  expect(doc.querySelector('video')).toBeNull()
  expect(wakeStatus(doc)).toBe('off')
})

test('native rejection falls back and playback interruptions clear the active status', async () => {
  const { doc, nav, request } = fakeWakeLock()
  const { play } = mockVideo()
  request.mockRejectedValueOnce(new DOMException('Permission denied', 'NotAllowedError'))
  expect(await acquireWakeLock({ doc, nav })).toBe('video')
  doc.querySelector('video')!.dispatchEvent(new Event('pause'))
  expect(wakeStatus(doc)).toBe('needs-tap')
  expect(doc.querySelector('video')).toBeNull()
  doc.dispatchEvent(new Event('click'))
  expect(play).toHaveBeenCalledTimes(2)
  await releaseWakeLock(doc)
  doc.dispatchEvent(new Event('click'))
  expect(play).toHaveBeenCalledTimes(2)
})

test('an automatic native request does not start media without opt-in', async () => {
  const { doc, nav, request } = fakeWakeLock()
  const { play } = mockVideo()
  request.mockRejectedValueOnce(new Error('Denied'))
  expect(await acquireWakeLock({ doc, nav, automatic: true })).toBe('unavailable')
  doc.dispatchEvent(new Event('click'))
  expect(play).not.toHaveBeenCalled()
  expect(await acquireWakeLock({ doc, nav })).toBe('video')
  await releaseWakeLock(doc)
})

test('blocked playback retries on a tap and releases on hide', async () => {
  const { doc, setVisibility } = fakeWakeLock()
  const { play } = mockVideo()
  play.mockRejectedValueOnce(new DOMException('Tap required', 'NotAllowedError'))
  const env = { doc, nav: {} as Navigator }
  expect(await acquireWakeLock(env)).toBe('unavailable')
  expect(doc.querySelector('video')).toBeNull()
  doc.dispatchEvent(new Event('click'))
  expect(await acquireWakeLock(env)).toBe('video')
  setVisibility('hidden')
  expect(doc.querySelector('video')).toBeNull()
  setVisibility('visible')
  expect(play).toHaveBeenCalledTimes(3)
  await releaseWakeLock(doc)
  setVisibility('visible')
  expect(play).toHaveBeenCalledTimes(3)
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

test('HTTP playback is opt-in and a saved off switch prevents both methods', async () => {
  const { doc, nav, request } = fakeWakeLock()
  const { play } = mockVideo()
  expect(isVideoFallbackEnabled()).toBe(false)
  setVideoFallbackEnabled(true)
  expect(isVideoFallbackEnabled()).toBe(true)
  setVideoFallbackEnabled(false)
  expect(await acquireWakeLock({ doc, nav })).toBe('unavailable')
  expect(request).not.toHaveBeenCalled()
  expect(play).not.toHaveBeenCalled()
})
