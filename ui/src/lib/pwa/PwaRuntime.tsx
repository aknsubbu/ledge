import { useEffect, useRef, useState } from 'react'
import { request } from '../../store/api'
import { resync, toast, useClient, useSlice, useStore } from '../../store/store'
import { createConnectionMonitor } from './connection'
import type { ConnState } from './connection'
import { DisconnectBanner } from './DisconnectBanner'
import { installGestureGuards } from './gestures'
import { acquireWakeLock, isVideoFallbackEnabled, releaseWakeLock, subscribeWakeStatus, wakeStatus } from './wakeLock'

async function probeMac() {
  if (!navigator.onLine) throw new Error('Network is offline')
  const store = useStore.getState()
  if (Object.keys(store.slices).length > 0 && !store.stale) return
  const response = await request('/api/snapshot', { signal: AbortSignal.timeout(2500) })
  await response.body?.cancel()
  // An HTTP response, including an expired session, confirms the Mac is reachable.
}

export function PwaRuntime() {
  const lan = useSlice('lan').data
  const isStandalone = (navigator as Navigator & { standalone?: boolean }).standalone === true ||
    window.matchMedia?.('(display-mode: standalone)').matches === true
  const isLanClient = useClient().kind === 'lan' || (lan === undefined ? isStandalone : lan.port === undefined)
  const monitor = useRef<ReturnType<typeof createConnectionMonitor> | null>(null)
  const [state, setState] = useState<ConnState>({ online: true, showBanner: false })

  useEffect(() => {
    if (!isLanClient) return
    // U1 exposes the interactive stage as #pad.
    const stage = document.querySelector<HTMLElement>('[data-stage], #pad')
    const removeGuards = stage && installGestureGuards(stage)
    const connection = createConnectionMonitor({ probe: probeMac })
    monitor.current = connection
    const unsubscribe = connection.subscribe(setState)
    connection.start()
    const stopWatching = subscribeWakeStatus(() => {
      if (wakeStatus() === 'needs-tap') toast('Tap Ledge to resume keeping the screen on.')
    })
    if (isVideoFallbackEnabled()) void acquireWakeLock({ automatic: true })
    return () => {
      stopWatching()
      void releaseWakeLock()
      removeGuards?.()
      unsubscribe()
      connection.stop()
      monitor.current = null
    }
  }, [isLanClient])

  function retryNow() {
    void resync()
    monitor.current?.retryNow()
  }

  // Automatic resume will use the P4 results. Manual Retry invokes the existing store resync.
  return isLanClient ? <DisconnectBanner state={state} onRetry={retryNow} /> : null
}
