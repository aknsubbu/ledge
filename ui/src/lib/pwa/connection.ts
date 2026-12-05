export type ConnState = { online: boolean; showBanner: boolean; retryInMs?: number }

type MonitorOptions = {
  probe: () => Promise<void>
  setTimer?: typeof setTimeout
  now?: () => number
  win?: Window
}

const retryDelays = [500, 1000, 2000, 4000, 8000]
const gracePeriod = 3000

export function createConnectionMonitor({
  probe, setTimer = setTimeout, now = Date.now, win = window,
}: MonitorOptions) {
  const listeners = new Set<(state: ConnState) => void>()
  let running = false
  let generation = 0
  let retryTimer: ReturnType<typeof setTimeout> | undefined
  let bannerTimer: ReturnType<typeof setTimeout> | undefined
  let failedAt: number | undefined
  let retryAt: number | undefined
  let attempt = 0

  function state(): ConnState {
    return {
      online: failedAt === undefined,
      showBanner: failedAt !== undefined && now() - failedAt >= gracePeriod,
      retryInMs: retryAt === undefined ? undefined : Math.max(0, retryAt - now()),
    }
  }

  function publish() {
    for (const listener of listeners) listener(state())
  }

  function scheduleBanner() {
    clearTimeout(bannerTimer)
    if (failedAt === undefined) return
    const graceRemaining = Math.max(0, gracePeriod - (now() - failedAt))
    if (graceRemaining > 0) {
      bannerTimer = setTimer(() => {
        publish()
        scheduleBanner()
      }, graceRemaining)
    } else if (retryAt !== undefined) {
      const retryRemaining = retryAt - now()
      if (retryRemaining > 0) {
        const nextSecond = retryRemaining % 1000 || 1000
        bannerTimer = setTimer(() => {
          publish()
          scheduleBanner()
        }, nextSecond)
      }
    }
  }

  function scheduleProbe(delay: number) {
    clearTimeout(retryTimer)
    retryAt = failedAt === undefined ? undefined : now() + delay
    retryTimer = setTimer(() => void runProbe(), delay)
    publish()
    scheduleBanner()
  }

  async function runProbe() {
    clearTimeout(retryTimer)
    const current = ++generation
    retryAt = undefined
    publish()
    try {
      await probe()
      if (!running || current !== generation) return
      failedAt = undefined
      attempt = 0
      scheduleProbe(2000)
    } catch {
      if (!running || current !== generation) return
      failedAt ??= now()
      const delay = retryDelays[Math.min(attempt, retryDelays.length - 1)]!
      attempt++
      scheduleProbe(delay)
    }
  }

  const retryNow = () => {
    if (running) void runProbe()
  }

  const onOffline = () => {
    generation++
    failedAt ??= now()
    scheduleProbe(retryDelays[0]!)
  }

  return {
    subscribe(listener: (state: ConnState) => void): () => void {
      listeners.add(listener)
      listener(state())
      return () => { listeners.delete(listener) }
    },
    start() {
      if (running) return
      running = true
      win.addEventListener('online', retryNow)
      win.addEventListener('offline', onOffline)
      retryNow()
    },
    retryNow,
    stop() {
      running = false
      generation++
      win.removeEventListener('online', retryNow)
      win.removeEventListener('offline', onOffline)
      clearTimeout(retryTimer)
      clearTimeout(bannerTimer)
      failedAt = undefined
      retryAt = undefined
      attempt = 0
    },
  }
}
