export type WakeMode = 'wakelock' | 'unavailable'
type Status = WakeMode | 'starting' | 'off'

const preferenceKey = 'ledge.keepawake'
let memoryPreference: boolean | undefined

export function isKeepAwakeEnabled(storage?: Storage): boolean {
  try {
    const prefs = storage ?? window.localStorage
    // Preserve existing opt-outs. No preference may start media playback.
    return (prefs.getItem(preferenceKey) ?? prefs.getItem('ledge.keepawake.video')) !== 'false'
  } catch {
    return memoryPreference ?? true
  }
}

export function setKeepAwakeEnabled(on: boolean, storage?: Storage): void {
  if (!storage) memoryPreference = on
  try {
    (storage ?? window.localStorage).setItem(preferenceKey, String(on))
  } catch {
    // Keep the switch usable in private browsing.
  }
}

export function supportsWakeLock(nav: Navigator = navigator) {
  return typeof nav.wakeLock?.request === 'function'
}

type WakeEnvironment = { nav?: Navigator; doc?: Document; storage?: Storage }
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
  let status: Status = 'unavailable'
  let pending: Promise<WakeMode> | undefined
  let sentinel: WakeLockSentinel | undefined
  let suspended = false
  const visible = () => !suspended && doc.visibilityState === 'visible'

  function publish(next: Status) {
    status = next
    if (doc === document) listeners.forEach((listener) => listener())
  }

  async function clear() {
    pending = undefined
    const previous = sentinel
    sentinel = undefined
    if (previous && !previous.released) await previous.release().catch(() => {})
  }

  function acquire(): Promise<WakeMode> {
    if (!visible()) return Promise.resolve('unavailable')
    if (pending) return pending
    if (sentinel && !sentinel.released) return Promise.resolve('wakelock')

    let request: Promise<WakeLockSentinel>
    try {
      request = nav.wakeLock.request('screen')
    } catch {
      publish('unavailable')
      return Promise.resolve('unavailable')
    }
    const attempt: Promise<WakeMode> = request.then(async (lock): Promise<WakeMode> => {
      // Visibility changes and switch-off invalidate requests still in flight.
      if (pending !== attempt) {
        if (!lock.released) await lock.release().catch(() => {})
        return 'unavailable'
      }
      pending = undefined
      if (lock.released) {
        publish('unavailable')
        return 'unavailable'
      }
      sentinel = lock
      lock.addEventListener('release', () => {
        if (sentinel !== lock) return
        sentinel = undefined
        if (visible()) void acquire()
        else publish('unavailable')
      }, { once: true })
      publish('wakelock')
      return 'wakelock'
    }, (): WakeMode => {
      if (pending === attempt) {
        pending = undefined
        publish('unavailable')
      }
      return 'unavailable'
    })
    pending = attempt
    publish('starting')
    return attempt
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
  doc.addEventListener('visibilitychange', visibility)
  doc.defaultView?.addEventListener('pagehide', hide)
  doc.defaultView?.addEventListener('pageshow', show)
  return {
    acquire,
    status: () => status,
    stop() {
      doc.removeEventListener('visibilitychange', visibility)
      doc.defaultView?.removeEventListener('pagehide', hide)
      doc.defaultView?.removeEventListener('pageshow', show)
      publish('off')
      return clear()
    },
  }
}

export async function acquireWakeLock(env: WakeEnvironment = {}): Promise<WakeMode> {
  const doc = env.doc ?? document
  const nav = env.nav ?? navigator
  if (!supportsWakeLock(nav) || !isKeepAwakeEnabled(env.storage)) return 'unavailable'
  let session = sessions.get(doc)
  if (!session) {
    session = createSession(doc, nav)
    sessions.set(doc, session)
  }
  return session.acquire()
}

export async function releaseWakeLock(doc: Document = document): Promise<void> {
  const session = sessions.get(doc)
  sessions.delete(doc)
  await session?.stop()
}
