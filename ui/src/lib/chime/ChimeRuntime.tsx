import { useEffect } from 'react'
import type { ClaudeSlice, TimerSlice } from '../../contract'
import { useClient, useStore } from '../../store/store'
import { playChime, unlockChime } from './chime'
import { attention, isNewAttention, type Attention } from './events'

type State = ReturnType<typeof useStore.getState>

// Chimes on a paired device when something new needs the person. It watches the store directly rather than
// renders: React can batch "the stream is back" with the next live update, which would hide a real request.
export function ChimeRuntime() {
  const paired = useClient().kind === 'lan'

  useEffect(() => {
    if (!paired) return
    const unlock = () => void unlockChime()
    document.addEventListener('click', unlock, true)
    document.addEventListener('touchend', unlock, true)

    let baseline: Attention | undefined
    let snapshots = 0
    const check = (state: State, previous: State) => {
      const claude = state.slices.claude?.data as ClaudeSlice | undefined
      if (!claude) return
      const next = attention(claude, state.slices.timer?.data as TimerSlice | undefined)
      // After a (re)load or a stall, what is waiting is old news.
      const old = !baseline || state.snapshots !== snapshots || state.stale || previous.stale
      if (!old && isNewAttention(baseline!, next)) void playChime()
      baseline = next
      snapshots = state.snapshots
    }
    check(useStore.getState(), useStore.getState())
    const stop = useStore.subscribe(check)

    return () => {
      stop()
      document.removeEventListener('click', unlock, true)
      document.removeEventListener('touchend', unlock, true)
    }
  }, [paired])

  return null
}
