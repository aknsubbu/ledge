import type { ClaudeSlice, TimerSlice } from '../../contract'

// What on the dashboard is currently asking for the person.
export type Attention = { approvals: Set<string>; sessions: Set<string>; timerDone: boolean }

export function attention(claude?: ClaudeSlice, timer?: TimerSlice): Attention {
  return {
    approvals: new Set(claude?.approvals.filter((a) => a.state === 'pending').map((a) => a.id)),
    sessions: new Set(claude?.sessions.filter((s) => s.status === 'needsYou').map((s) => s.id)),
    timerDone: timer?.state === 'done',
  }
}

export function isNewAttention(prev: Attention, next: Attention): boolean {
  return (
    [...next.approvals].some((id) => !prev.approvals.has(id)) ||
    [...next.sessions].some((id) => !prev.sessions.has(id)) ||
    (next.timerDone && !prev.timerDone)
  )
}
