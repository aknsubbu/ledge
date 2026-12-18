import { useSyncExternalStore } from 'react'
import {
  acquireWakeLock,
  releaseWakeLock,
  setKeepAwakeEnabled,
  subscribeWakeStatus,
  supportsWakeLock,
  wakeStatus,
} from '../../../lib/pwa/wakeLock'

const messages = {
  starting: 'Requesting screen wake lock…',
  wakelock: 'Screen Wake Lock active',
  unavailable: 'Keep-awake paused. The screen may lock.',
}

export function ThisDevice() {
  const status = useSyncExternalStore(subscribeWakeStatus, wakeStatus)
  const supported = supportsWakeLock()
  function toggle(enabled: boolean) {
    setKeepAwakeEnabled(enabled)
    if (enabled) void acquireWakeLock()
    else void releaseWakeLock()
  }

  return (
    <div className="row">
      <h3>This device</h3>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" disabled={!supported} checked={supported && status !== 'off'}
          onChange={(e) => toggle(e.target.checked)} />
        Keep screen on
      </label>
      {!supported && (
        <p className="m">
          {window.isSecureContext
            ? 'This browser doesn’t support screen wake lock.'
            : 'To use this switch, enable HTTPS on the Mac and open the secure Ledge address on this iPad.'}
          {' '}You can also adjust Auto-Lock in iPad Settings → Display &amp; Brightness.
        </p>
      )}
      {status !== 'off' && <p className="m" role="status">{messages[status]}</p>}
      {status === 'unavailable' && <button type="button" onClick={() => void acquireWakeLock()}>Try again</button>}
    </div>
  )
}
