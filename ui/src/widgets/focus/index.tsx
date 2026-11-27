import { StatusGate } from '../../components/StatusGate'
import { fmtTimer, remainingFrom } from '../../screens/day/timer'
import type { ScreenName } from '../../screens'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [4, 2, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'day'

// Server-side focus timer (the `timer` slice), so every client shows the same countdown.
export function Component() {
  const timer = useSlice('timer')
  const now = Math.floor(Date.now() / 1000)
  return (
    <StatusGate slice={timer} label="Focus">
      {(t) => (
        <>
          <div className="l">Focus</div>
          <div className="mid">{fmtTimer(remainingFrom(t, now))}</div>
          <div className="m">{t.state === 'idle' ? 'tap to start' : 'remaining'}</div>
        </>
      )}
    </StatusGate>
  )
}
