import { useEffect, useRef } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'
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
    <div className="w c">
      <div className="l">Focus timer</div>
      <StatusGate slice={slice}>{(d) => <div className="big" id="tm">{fmtTimer(remainingFrom(d, now))}</div>}</StatusGate>
      <div className="g">
        <button
          type="button"
          className="on"
          id="go"
          disabled={disabled}
          title={title}
          onClick={() => void act(running ? 'timer.pause' : 'timer.start')}
        >
          {running ? 'Pause' : 'Start'}
        </button>
        <button type="button" id="rst" disabled={disabled} title={title} onClick={() => void act('timer.reset')}>
          Reset
        </button>
      </div>
    </div>
  )
}
