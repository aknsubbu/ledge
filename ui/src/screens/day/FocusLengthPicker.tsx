import type { TimerSlice } from '../../contract'
import { act, useCanAct } from '../../store/store'
import { fmtTimer } from './timer'
import './focus-length.css'

const presets = [15, 25, 45, 60]

export function FocusLengthPicker({ timer }: { timer: TimerSlice }) {
  const canAct = useCanAct()
  if (!canAct || (timer.state !== 'idle' && timer.state !== 'done')) return null

  const minutes = timer.durationSec / 60
  const nudge = (delta: number) => Math.max(1, Math.min(180, Math.round(minutes) + delta))
  return (
    <select
      className="focus-length"
      aria-label="Focus length"
      value={minutes}
      onPointerDown={(event) => event.stopPropagation()}
      onChange={(event) => {
        const value = event.currentTarget.value
        const next = value === 'decrease' ? nudge(-5) : value === 'increase' ? nudge(5) : Number(value)
        void act('timer.reset', { durationSec: next * 60 })
      }}
    >
      {!presets.includes(minutes) && (
        <option value={minutes} disabled>{Number.isInteger(minutes) ? `${minutes} min` : fmtTimer(timer.durationSec)}</option>
      )}
      {presets.map((m) => <option key={m} value={m}>{m} min</option>)}
      <option value="decrease" disabled={minutes <= 1}>−5 min</option>
      <option value="increase" disabled={minutes >= 180}>+5 min</option>
    </select>
  )
}
