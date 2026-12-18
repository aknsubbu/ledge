import clip from './keepawake.mp4?inline'

export type WakeMode = 'wakelock' | 'video' | 'unavailable'
type Status = WakeMode | 'starting' | 'needs-tap' | 'off'

const preferenceKey = 'ledge.keepawake.video'
let memoryPreference: boolean | undefined

function preference(storage?: Storage) {
  try {
    const value = (storage ?? window.localStorage).getItem(preferenceKey)
    return value === null ? undefined : value !== 'false'
  } catch {
    // Keep the switch usable in private browsing.
    return memoryPreference
  }
}

export function isVideoFallbackEnabled(storage?: Storage): boolean {
  // A silent audio track can interrupt other media. On HTTP wait for explicit opt-in.
  return preference(storage) ?? !!navigator.wakeLock
}

export function setVideoFallbackEnabled(on: boolean, storage?: Storage): void {
  if (!storage) memoryPreference = on
  try {
    (storage ?? window.localStorage).setItem(preferenceKey, String(on))
  } catch {
    // Storage may be unavailable in browser privacy modes.
  }
}

type WakeEnvironment = { nav?: Navigator; doc?: Document; storage?: Storage; automatic?: boolean }
type Attempt = {
  result: Promise<WakeMode>
  sentinel?: WakeLockSentinel
  video?: HTMLVideoElement
}
const sessions = new WeakMap<Document, ReturnType<typeof createSession>>()
const listeners = new Set<() => void>()

export function subscribeWakeStatus(listener: () => void) {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

export function wakeStatus(doc: Document = document): Status {
  return sessions.get(doc)?.status() ?? 'off'
}

function createSession(doc: Document, nav: Navigator) {
  let status: Status = 'starting'
  let current: Attempt | undefined
  let allowVideo = false
  let suspended = false
  const visible = () => !suspended && doc.visibilityState === 'visible'
  function publish(next: Status) {
    status = next
    if (doc === document) listeners.forEach((listener) => listener())
  }

  async function clear() {
    const previous = current
    current = undefined
    const video = previous?.video
    if (video) {
      video.pause()
      video.removeAttribute('src')
      video.remove()
    }
    const sentinel = previous?.sentinel
    if (sentinel && !sentinel.released) await sentinel.release().catch(() => {})
  }

  function interrupted(attempt: Attempt) {
    if (current !== attempt) return
    void clear()
    publish(visible() ? 'needs-tap' : 'unavailable')
  }

  async function start(attempt: Attempt, retryVideo: boolean): Promise<WakeMode> {
    if (!retryVideo && nav.wakeLock) {
      try {
        const sentinel = await nav.wakeLock.request('screen')
        if (current !== attempt) {
          if (!sentinel.released) await sentinel.release()
          return 'unavailable'
        }
        if (!sentinel.released) {
          attempt.sentinel = sentinel
          sentinel.addEventListener('release', () => {
            if (current !== attempt) return
            current = undefined
            if (visible()) void acquire()
            else publish('unavailable')
          }, { once: true })
          return 'wakelock'
        }
      } catch {
        // Safari may expose the API but deny this request.
      }
    }
    if (current !== attempt || !visible() || !allowVideo) return 'unavailable'

    // WebKit excludes muted, video-only and looped media from display sleep prevention.
    // This inline H.264 clip contains a silent AAC track. Seek before the end instead
    // of setting loop. Keep the pixel in the viewport and play within the user's tap.
    const video = doc.createElement('video')
    attempt.video = video
    video.playsInline = true
    video.disablePictureInPicture = true
    video.disableRemotePlayback = true
    video.setAttribute('aria-hidden', 'true')
    video.style.cssText = 'position:fixed;bottom:0;left:0;width:1px;height:1px;pointer-events:none'
    video.src = clip
    video.ontimeupdate = () => {
      if (video.currentTime >= video.duration - 2) video.currentTime = 0
    }
    video.onpause = video.onerror = video.onended = () => interrupted(attempt)
    doc.body.append(video)
    try {
      await video.play()
      return current === attempt ? 'video' : 'unavailable'
    } catch {
      return 'unavailable'
    }
  }

  function acquire(optIn = false): Promise<WakeMode> {
    if (optIn) allowVideo = true
    if (!visible()) return Promise.resolve('unavailable')
    if (current) return current.result
    const attempt: Attempt = { result: Promise.resolve('unavailable') }
    current = attempt
    // On a retry, use the tap for playback before awaiting any permission requests.
    const retryVideo = optIn && (status === 'unavailable' || status === 'needs-tap')
    attempt.result = start(attempt, retryVideo).then((mode) => {
      if (current !== attempt) return 'unavailable'
      if (mode === 'unavailable') void clear()
      publish(mode === 'unavailable' && attempt.video && !retryVideo ? 'needs-tap' : mode)
      return mode
    })
    publish('starting')
    return attempt.result
  }

  function visibility() {
    if (visible()) void acquire()
    else {
      void clear()
      publish('unavailable')
    }
  }
  function hide() {
    suspended = true
    visibility()
  }
  function show() {
    suspended = false
    visibility()
  }
  function retry() {
    if (status === 'needs-tap') void acquire(true)
  }
  doc.addEventListener('visibilitychange', visibility)
  doc.defaultView?.addEventListener('pagehide', hide)
  doc.defaultView?.addEventListener('pageshow', show)
  // Safari may require fresh user activation after a reload or app switch.
  doc.addEventListener('click', retry)
  return {
    acquire,
    status: () => status,
    stop() {
      doc.removeEventListener('visibilitychange', visibility)
      doc.defaultView?.removeEventListener('pagehide', hide)
      doc.defaultView?.removeEventListener('pageshow', show)
      doc.removeEventListener('click', retry)
      publish('off')
      return clear()
    },
  }
}

export async function acquireWakeLock(env: WakeEnvironment = {}): Promise<WakeMode> {
  const doc = env.doc ?? document
  const enabled = preference(env.storage)
  if (enabled === false) return 'unavailable'
  let session = sessions.get(doc)
  if (!session) {
    session = createSession(doc, env.nav ?? navigator)
    sessions.set(doc, session)
  }
  return session.acquire(!env.automatic || enabled === true)
}

export async function releaseWakeLock(doc: Document = document): Promise<void> {
  const session = sessions.get(doc)
  sessions.delete(doc)
  await session?.stop()
}
