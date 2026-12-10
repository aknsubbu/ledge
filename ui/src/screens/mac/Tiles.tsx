import { act, useCanAct, useSlice } from '../../store/store'

// Mute mic, camera indicator, focus and keep awake. Camera has no action: it is a status, never a button.
export function Tiles() {
  const canAct = useCanAct()
  const audio = useSlice('audio')
  const camera = useSlice('camera')
  const focus = useSlice('focus')
  const display = useSlice('display')

  const deny = canAct ? undefined : 'View-only device'
  const muted = audio.data?.inputMuted
  const inUse = camera.data?.inUse
  const focusOn = focus.data?.on
  const focusSupported = focus.data?.supported
  const keepAwake = display.data?.keepAwake

  return (
    <div className="tiles">
      <button
        type="button"
        className={muted === true ? 'tg tile on' : 'tg tile'}
        data-tint="mic"
        aria-pressed={muted === true}
        disabled={muted === undefined || !canAct}
        title={muted === undefined ? 'Not supported by this input' : deny}
        onClick={() => void act('audio.setInputMuted', { muted: !muted })}
      >
        <i className="cir">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <rect x="9" y="3" width="6" height="11" rx="3" />
          <path d="M6 11a6 6 0 0012 0M12 17v4" />
        </svg>
        </i>
        <span>Mute mic</span>
      </button>
      <div role="status" className={inUse === true ? 'tile on' : 'tile'} data-tint="camera">
        <i className="cir">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <rect x="3" y="7" width="13" height="10" rx="2" />
          <path d="M16 11l5-3v8l-5-3" />
        </svg>
        </i>
        <span>{camera.data === undefined ? '—' : inUse ? 'Camera in use' : 'Camera idle'}</span>
      </div>
      <button
        type="button"
        className={focusOn === true ? 'tg tile on' : 'tg tile'}
        data-tint="focus"
        aria-pressed={focusOn === true}
        disabled={focusSupported !== true || !canAct}
        title={focusSupported === false ? 'Not supported on this Mac' : deny}
        onClick={() => void act('focus.set', { on: !focusOn })}
      >
        <i className="cir">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <path d="M19 14A8 8 0 0110 5a8 8 0 109 9z" />
        </svg>
        </i>
        <span>Focus</span>
      </button>
      <button
        type="button"
        className={keepAwake === true ? 'tg tile on' : 'tg tile'}
        data-tint="awake"
        aria-pressed={keepAwake === true}
        disabled={keepAwake === undefined || !canAct}
        title={deny}
        onClick={() => void act('power.keepAwake', { on: !keepAwake })}
      >
        <i className="cir">
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <circle cx="12" cy="12" r="4" />
          <path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2" />
        </svg>
        </i>
        <span>Keep awake</span>
      </button>
    </div>
  )
}
