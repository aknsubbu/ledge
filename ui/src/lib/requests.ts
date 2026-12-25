import type { Approval, ClaudeSlice } from '../contract'

/** Requests still waiting for an answer, the one that runs out first at the front. */
export const pendingApprovals = (claude?: ClaudeSlice): Approval[] =>
  (claude?.approvals ?? []).filter((a) => a.state === 'pending').sort((a, b) => a.deadlineAt - b.deadlineAt)

/** Requests, plus sessions that need the person with no request to answer here. */
export function waitingCount(claude?: ClaudeSlice): number {
  const pending = pendingApprovals(claude)
  const asked = new Set(pending.map((a) => a.sessionId))
  return pending.length + (claude?.sessions ?? []).filter((s) => s.status === 'needsYou' && !asked.has(s.id)).length
}
