export type WakeMode = 'wakelock' | 'video' | 'unavailable'

const preferenceKey = 'ledge.keepawake.video'
let fallbackEnabled = true

export function isVideoFallbackEnabled(storage?: Storage): boolean {
  try {
    const value = (storage ?? window.localStorage).getItem(preferenceKey)
    return value === null ? fallbackEnabled : value !== 'false'
  } catch {
    return fallbackEnabled
  }
}

export function setVideoFallbackEnabled(on: boolean, storage?: Storage): void {
  if (!storage) fallbackEnabled = on
  try {
    (storage ?? window.localStorage).setItem(preferenceKey, String(on))
  } catch {
    // Storage may be unavailable in browser privacy modes.
  }
}

type WakeEnvironment = { nav?: Navigator; doc?: Document; storage?: Storage }
type ActiveLock = {
  pending: Promise<WakeLockSentinel>
  released?: boolean
  removeVisibilityListener?: () => void
}
const activeLocks = new WeakMap<Document, ActiveLock>()

export async function acquireWakeLock(env: WakeEnvironment = {}): Promise<WakeMode> {
  const nav = env.nav ?? navigator
  const doc = env.doc ?? document
  if (!nav.wakeLock || doc.visibilityState === 'hidden') return 'unavailable'

  let active = activeLocks.get(doc)
  if (!active || active.released) {
    active?.removeVisibilityListener?.()
    try {
      active = { pending: nav.wakeLock.request('screen') }
    } catch {
      return 'unavailable'
    }
    activeLocks.set(doc, active)
    const lock = active
    void lock.pending.then((sentinel) => {
      if (activeLocks.get(doc) !== lock) return
      sentinel.addEventListener('release', () => {
        if (activeLocks.get(doc) !== lock) return
        lock.released = true
        const reacquire = () => {
          if (doc.visibilityState !== 'visible') return
          lock.removeVisibilityListener?.()
          if (activeLocks.get(doc) !== lock) return
          activeLocks.delete(doc)
          void acquireWakeLock({ nav, doc })
        }
        lock.removeVisibilityListener = () => doc.removeEventListener('visibilitychange', reacquire)
        doc.addEventListener('visibilitychange', reacquire)
      }, { once: true })
    }, () => {
      if (activeLocks.get(doc) === lock) activeLocks.delete(doc)
    })
  }

  try {
    const sentinel = await active.pending
    return activeLocks.get(doc) === active && !sentinel.released ? 'wakelock' : 'unavailable'
  } catch {
    // The HTTP playback technique awaits the P4 device run.
    return 'unavailable'
  }
}

export async function releaseWakeLock(doc: Document = document): Promise<void> {
  const active = activeLocks.get(doc)
  if (!active) return

  activeLocks.delete(doc)
  active.removeVisibilityListener?.()
  try {
    const sentinel = await active.pending
    if (!sentinel.released) await sentinel.release()
  } catch {
    // There is no lock to release if acquisition failed.
  }
}
