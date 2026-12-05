import { useState } from 'react'
import { acquireWakeLock, isVideoFallbackEnabled, releaseWakeLock, setVideoFallbackEnabled } from '../../../lib/pwa/wakeLock'
import type { WakeMode } from '../../../lib/pwa/wakeLock'

const messages: Record<WakeMode, string> = {
  wakelock: 'Screen Wake Lock active',
  video: 'Video fallback active',
  unavailable: 'Keep-awake unavailable',
}

export function ThisDevice() {
  const [enabled, setEnabled] = useState(isVideoFallbackEnabled)
  const [mode, setMode] = useState<WakeMode>()
  const [busy, setBusy] = useState(false)

  async function toggle() {
    const next = !enabled
    setVideoFallbackEnabled(next)
    setEnabled(next)
    setMode(undefined)
    setBusy(true)
    try {
      if (next) setMode(await acquireWakeLock())
      else await releaseWakeLock()
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="row">
      <h3>This device</h3>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" checked={enabled} disabled={busy} onChange={() => void toggle()} />
        Keep screen on
      </label>
      {mode && <p className="m" role="status">{messages[mode]}</p>}
      {(mode === 'video' || mode === 'unavailable') && <p className="m">Use HTTPS for a secure keep-awake</p>}
    </div>
  )
}
