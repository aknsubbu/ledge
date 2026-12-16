import type { ReactNode } from 'react'
import type { TimerSlice } from '../../contract'
import { act, useCanAct } from '../../store/store'
import { fmtTimer } from './timer'
import './focus-length.css'

const presets = [15, 25, 45, 60]

const settable = (timer: TimerSlice) => timer.state === 'idle' || timer.state === 'done'
const setLength = (minutes: number) => void act('timer.reset', { durationSec: minutes * 60 })

/** Day screen: every length at once, one tap each. Stays in place, disabled, while a session is on. */
export function FocusLengthSegments({ timer }: { timer: TimerSlice }) {
  const canAct = useCanAct()
  return (
    <div className="focus-segments" role="group" aria-label="Focus length">
      {presets.map((m) => (
        <button
          key={m}
          type="button"
          aria-pressed={timer.durationSec === m * 60}
          disabled={!canAct || !settable(timer)}
          title={canAct ? undefined : 'View-only device'}
          onClick={() => setLength(m)}
        >
          {m} min
        </button>
      ))}
    </div>
  )
}

/** Home widget: the large time is the control, and a tap moves to the next length. */
export function FocusLengthTap({ timer, children }: { timer: TimerSlice; children: ReactNode }) {
  const canAct = useCanAct()
  if (!canAct || !settable(timer)) return <>{children}</>

  const minutes = timer.durationSec / 60
  const label = Number.isInteger(minutes) ? `${minutes} min` : fmtTimer(timer.durationSec)
  return (
    <button
      type="button"
      className="focus-length"
      aria-label={`Focus length: ${label}`}
      onClick={() => setLength(presets.find((m) => m > minutes) ?? presets[0])}
    >
      {children}
    </button>
  )
}
