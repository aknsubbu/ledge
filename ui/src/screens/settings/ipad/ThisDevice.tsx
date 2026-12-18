import { useSyncExternalStore } from 'react'
import {
  acquireWakeLock,
  releaseWakeLock,
  setVideoFallbackEnabled,
  subscribeWakeStatus,
  wakeStatus,
} from '../../../lib/pwa/wakeLock'

const messages = {
  starting: 'Requesting screen wake lock…',
  wakelock: 'Screen Wake Lock active',
  video: 'Silent video playing to keep the screen on.',
  'needs-tap': 'Keep-awake paused. Tap to resume or the screen may lock.',
  unavailable: 'Keep-awake paused. The screen may lock.',
}

export function ThisDevice() {
  const status = useSyncExternalStore(subscribeWakeStatus, wakeStatus)
  const paused = status === 'needs-tap' || status === 'unavailable'
  function toggle(enabled: boolean) {
    setVideoFallbackEnabled(enabled)
    if (enabled) void acquireWakeLock()
    else void releaseWakeLock()
  }

  return (
    <div className="row">
      <h3>This device</h3>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" checked={status !== 'off'} onChange={(e) => toggle(e.target.checked)} />
        Keep screen on
      </label>
      {status !== 'off' && <p className="m" role="status">{messages[status]}</p>}
      {paused && <button type="button" onClick={() => toggle(true)}>Try again</button>}
      {(!navigator.wakeLock || status === 'video' || paused) && (
        <p className="m">Silent video may interrupt other audio. Use HTTPS for native screen wake lock.</p>
      )}
    </div>
  )
}
