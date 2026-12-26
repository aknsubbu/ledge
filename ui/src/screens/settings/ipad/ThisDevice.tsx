import { useSyncExternalStore } from 'react'
import { chimeOn, chimeSupported, chimeUnlocked, setChimeOn, subscribeChime } from '../../../lib/chime/chime'
import { nightOn, setNightOn, subscribeNight } from '../../../lib/night/night'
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

function ChimeSwitch() {
  const supported = chimeSupported()
  const on = useSyncExternalStore(subscribeChime, chimeOn)
  const unlocked = useSyncExternalStore(subscribeChime, chimeUnlocked)

  return (
    <>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" disabled={!supported} checked={supported && on}
          onChange={(e) => setChimeOn(e.target.checked)} />
        Chime
      </label>
      {!supported && <p className="m">This browser can’t play a chime without interrupting other audio.</p>}
      {supported && on && !unlocked && <p className="m">Tap anywhere to turn on sound</p>}
    </>
  )
}

function NightSwitch() {
  const on = useSyncExternalStore(subscribeNight, nightOn)

  return (
    <>
      <label className="ipad-switch">
        <input type="checkbox" role="switch" checked={on} onChange={(e) => setNightOn(e.target.checked)} />
        Red tint at night
      </label>
      <p className="m">Dim red from sunset to sunrise in the weather city.</p>
    </>
  )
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
      <ChimeSwitch />
      <NightSwitch />
    </div>
  )
}
