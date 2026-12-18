import { AgentIcon } from '../../components/AgentIcon'
import type { Approval } from '../../contract'
import { useApprovalModal } from '../../components/approval/useApprovalModal'
import { agentName, basename } from '../../lib/agents'

/** Pending approval requests across all agents, shown only while at least one awaits a tap. */
export function WaitingList({ approvals }: { approvals: Approval[] }) {
  const open = useApprovalModal((s) => s.open)
  const pending = approvals.filter((a) => a.state === 'pending')
  if (pending.length === 0) return null

  return (
    <div className="w waiting-list">
      <div className="l">Waiting for you</div>
      {pending.map((a) => (
        <div key={a.id} className="li waiting-row" data-agent={a.agent ?? 'claude'}>
          <div className="grow0">
            <b><AgentIcon agent={a.agent} />{`${agentName(a.agent)} · ${basename(a.cwd)}`}</b>
            <div className="m waiting-summary">{a.summary}</div>
          </div>
          <button type="button" className="on" onClick={() => open(a.id)}>
            Review
          </button>
        </div>
      ))}
    </div>
  )
}
