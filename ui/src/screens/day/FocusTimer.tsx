import { useEffect, useRef } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'
import { Gauge } from '../../widgets/shared/Gauge'
import { FocusLengthPicker } from './FocusLengthPicker'
import { fmtTimer, remainingFrom } from './timer'
import { useNow } from './useNow'

// Focus timer. The state lives in the server-side `timer` slice so every client agrees; the UI only counts down.
export function FocusTimer() {
  const slice = useSlice('timer')
  const canAct = useCanAct()
  const now = useNow()
  const state = slice.data?.state
  const prev = useRef<typeof state>(undefined)

  useEffect(() => {
    if (prev.current !== undefined && prev.current !== 'done' && state === 'done') toast('Focus session done')
    prev.current = state
  }, [state])

  const running = state === 'running'
  const disabled = !canAct || slice.status !== 'ok'
  const title = canAct ? undefined : 'View-only device'

  return (
    <div className="w c ftm">
      <div className="ft-heading">
        <div className="l">Focus timer</div>
        {slice.status === 'ok' && slice.data && <FocusLengthPicker timer={slice.data} />}
      </div>
      <div className="ft-row">
        <button type="button" className="ft-btn" id="rst" disabled={disabled} title={title} onClick={() => void act('timer.reset')}>
          Reset
        </button>
        <StatusGate slice={slice}>
          {(d) => {
            const left = remainingFrom(d, now)
            return (
              <Gauge pct={left === null || !d.durationSec ? null : (left / d.durationSec) * 100} color="var(--orange)" stroke={4}>
                <div className="big" id="tm">
                  {fmtTimer(left)}
                </div>
              </Gauge>
            )
          }}
        </StatusGate>
        <button
          type="button"
          className="ft-btn go"
          id="go"
          disabled={disabled}
          title={title}
          onClick={() => void act(running ? 'timer.pause' : 'timer.start')}
        >
          {running ? 'Pause' : 'Start'}
        </button>
      </div>
    </div>
  )
}
