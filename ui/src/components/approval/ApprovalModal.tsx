import { useEffect } from 'react'
import type { Approval, Session } from '../../contract'
import { agentName, basename } from '../../lib/agents'
import { toast, useCanAct, useSlice } from '../../store/store'
import { Gauge } from '../../widgets/shared/Gauge'
import { ApprovalDiff } from './ApprovalDiff'
import './approval.css'
import { decide, useApprovalModal } from './useApprovalModal'
import { useNow } from './useNow'

export function ApprovalModal() {
  const { openId, deciding, draft, close } = useApprovalModal()
  const claude = useSlice('claude')
  const settings = useSlice('settings')
  const canAct = useCanAct()
  const now = useNow()

  const approvals: Approval[] | undefined = claude.status === 'ok' ? claude.data?.approvals : undefined
  const found = approvals?.find((a) => a.id === openId)
  const left = found?.state ?? 'gone'
  const typed = draft?.text.trim() ?? ''
  // The Mac drops an ended request a few seconds later, and a typed note must not vanish with it.
  const approval = found ?? (typed ? draft?.about : undefined)
  const ended = !!approvals && left !== 'pending'
  // The Mac can report our own answer before it replies to it, so "not sent" waits until nothing is on its way.
  const lost = ended && !!typed && deciding !== openId

  // The terminal answer is only inferred (S1): the approval leaves `pending` without our own decision.
  useEffect(() => {
    if (!openId || !ended || deciding === openId || typed) return
    close()
    toast(left === 'expired' ? 'Request expired' : 'Answered elsewhere')
  }, [openId, ended, deciding, left, typed, close])

  if (!openId || !approval) return null
  const session: Session | undefined = claude.data?.sessions.find((s) => s.id === approval.sessionId)
  const secs = Math.max(0, approval.deadlineAt - now)
  const total = approval.deadlineAt - approval.createdAt
  const denyMode = settings.data?.onApprovalTimeout === 'deny'
  const countdown =
    approval.agent === 'grok'
      ? `denied in ${secs}s`
      : denyMode
        ? `auto-deny in ${secs}s`
        : `falls back to your terminal in ${secs}s`
  const scope = approval.sessionScope ?? []
  const risky = /TRUNCATED|symlink|NOT resolved|SANDBOX DISABLED|scroll to read all|not identified|may be incomplete|unprintable/.test(
    approval.detail ?? approval.summary,
  )
  const disabledProps = canAct ? {} : { disabled: true, title: 'View-only device' }

  return (
    <div id="ap" style={{ display: 'grid' }}>
      <div key={approval.id} className={approval.changes?.length ? 'w wide' : 'w'}>
        <div className="r">
          <b>
            {agentName(approval.agent)} · {session?.project ?? basename(approval.cwd)} wants to use {approval.tool}
          </b>
          {!lost && (
            <span className="ap-count">
              <Gauge pct={total > 0 ? (secs / total) * 100 : null} color="var(--orange)" stroke={14} />
              <span>{countdown}</span>
            </span>
          )}
        </div>
        {risky && (
          <div className="warn" role="alert">
            Part of this request may be hidden, or it reaches further than it looks. Check it in the terminal before allowing.
          </div>
        )}
        <pre className={approval.detail != null ? 'detail' : undefined}>{approval.detail ?? approval.summary}</pre>
        {approval.note && <div className="ap-note">{agentName(approval.agent)} says: {approval.note}</div>}
        {approval.changes?.map((change, index, changes) => (
          <ApprovalDiff
            key={index}
            change={change}
            number={index + 1}
            total={changes.length}
            write={approval.tool === 'Write' || approval.tool === 'NotebookEdit'}
          />
        ))}
        <div className="m">cwd: {approval.cwd}</div>
        {lost ? (
          <>
            <div className="warn" role="alert">
              This request has ended, so your note was not sent. You can still copy it.
            </div>
            <input className="ap-words" aria-label="Note" readOnly value={draft?.text ?? ''} />
            <button type="button" className="dec ap-close" onClick={close}>
              Close
            </button>
          </>
        ) : (
          <>
          <div className="r">
            <button type="button" className="dec" {...disabledProps} onClick={() => void decide(approval.id, 'deny')}>
              Deny
            </button>
            <button type="button" className="dec on" {...disabledProps} onClick={() => void decide(approval.id, 'allow')}>
              Allow once
            </button>
          </div>
          {scope.length > 0 && (
            <button
              type="button"
              className="dec ap-session"
              {...disabledProps}
              onClick={() => void decide(approval.id, 'allowSession')}
            >
              {scope.length === 1 ? `Allow ${scope[0]} for this session` : ['Allow for this session', ...scope].join('\n')}
            </button>
          )}
            {draft ? (
              <form
                className="r"
                onSubmit={(event) => {
                  event.preventDefault()
                  if (typed) void decide(approval.id, 'deny', typed)
                }}
              >
                <input
                  autoFocus
                  className="ap-words"
                  aria-label="Note"
                  placeholder={`Tell ${agentName(approval.agent)} what to do instead`}
                  maxLength={500}
                  enterKeyHint="send"
                  value={draft.text}
                  onChange={(event) =>
                    useApprovalModal.setState({ draft: { about: draft.about, text: event.target.value } })
                  }
                />
                <button type="submit" className="dec ap-send" disabled={!canAct || !typed}>
                  Send
                </button>
              </form>
            ) : (
              <button
                type="button"
                className="ap-link"
                {...disabledProps}
                onClick={() => useApprovalModal.setState({ draft: { about: approval, text: '' } })}
              >
                Deny with a note…
              </button>
            )}
          </>
        )}
      </div>
    </div>
  )
}
