import { useApprovalModal } from '../components/approval/useApprovalModal'
import { agentName, basename } from '../lib/agents'
import { pendingApprovals } from '../lib/requests'
import { useSlice } from '../store/store'
import { useUi } from '../store/ui'
import './requests.css'

/** Says a request is waiting on every screen but AI, which lists them. It only opens the pop-up; deciding stays there. */
export function RequestBanner() {
  const claude = useSlice('claude')
  const screen = useUi((s) => s.screen)
  const { openId, open } = useApprovalModal()
  const data = claude.status === 'ok' ? claude.data : undefined
  const [first, ...rest] = pendingApprovals(data)
  if (!first || openId || screen === 'claude') return null
  const project = data?.sessions.find((s) => s.id === first.sessionId)?.project ?? basename(first.cwd)

  return (
    <button type="button" className="req-banner" onClick={() => open(first.id)}>
      <i />
      <b>{`${agentName(first.agent)} · ${project} wants to use ${first.tool}`}</b>
      {rest.length > 0 && <small>+{rest.length} more</small>}
      <span>Review</span>
    </button>
  )
}
