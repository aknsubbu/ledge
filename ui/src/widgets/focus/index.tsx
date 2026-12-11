import { StatusGate } from '../../components/StatusGate'
import { MediaIcon } from '../../components/media/icons'
import type { TimerSlice } from '../../contract'
import { fmtClock } from '../../lib/format'
import type { ScreenName } from '../../screens'
import { FocusLengthPicker } from '../../screens/day/FocusLengthPicker'
import { fmtTimer, remainingFrom } from '../../screens/day/timer'
import { useNow } from '../../screens/day/useNow'
import { act, useCanAct, useSlice } from '../../store/store'
import { Gauge } from '../shared/Gauge'
import { sizeOf } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './focus.css'

export const defaultRect: Rect = [4, 2, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'day'

function status(t: TimerSlice): string {
  if (t.state === 'running') return t.endsAt === undefined ? 'Running' : `Ends ${fmtClock(t.endsAt)}`
  return t.state === 'paused' ? 'Paused' : t.state === 'done' ? 'Done' : 'Ready'
}

// Server-side focus timer (the `timer` slice), so every client shows the same countdown.
export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const timer = useSlice('timer')
  const canAct = useCanAct()
  const now = useNow()
  const size = sizeOf(rect)
  // The time sits inside the ring on narrow sizes and beside it on wide ones.
  const inRing = size === 's' || size === 't' || size === 'l'
  const gate = canAct ? {} : { disabled: true, title: 'View-only device' }
  return (
    <StatusGate slice={timer} label="Focus" variant="widget">
      {(t) => {
        const left = remainingFrom(t, now)
        const pct = left === null || !t.durationSec ? null : (left / t.durationSec) * 100
        const running = t.state === 'running'
        const time = <div className="fc-time">{fmtTimer(left)}</div>
        return (
          <div className="wg wg-focus" data-size={size}>
            {size !== 'm' && (
              <Gauge pct={pct} color="var(--orange)" stroke={9}>
                {inRing ? time : <span className="fc-glyph">⏱</span>}
              </Gauge>
            )}
            <div className="fc-body">
              <div className="fc-label">Focus</div>
              {!inRing && time}
              <div className="fc-status">
                <span>{status(t)}</span>
                <FocusLengthPicker timer={t} />
              </div>
            </div>
            {size !== 's' && (
              <div className="fc-buttons">
                <button type="button" className="fc-btn grey" aria-label="Reset" {...gate} onClick={() => void act('timer.reset')}>
                  ✕
                </button>
                <button
                  type="button"
                  className="fc-btn"
                  aria-label={running ? 'Pause' : 'Start'}
                  {...gate}
                  onClick={() => void act(running ? 'timer.pause' : 'timer.start')}
                >
                  <MediaIcon name={running ? 'pause' : 'play'} />
                </button>
              </div>
            )}
          </div>
        )
      }}
    </StatusGate>
  )
}
