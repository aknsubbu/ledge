import { AgentIcon } from '../../components/AgentIcon'
import type { Session } from '../../contract'
import { agentName, isClaudeSession } from '../../lib/agents'
import { fmtClock, fmtDuration, fmtPct } from '../../lib/format'
import { BUTTONS, CHIP } from './logic'

type Props = {
  session: Session
  selected: boolean
  now: number
  canAct: boolean
  onSelect: () => void
  onReview: () => void
  onInject: (templateId: string, defaultLabel: string) => void
  onInterrupt: () => void
}

const SHORTCUTS: Record<string, [id: string, defaultLabel: string]> = {
  Diff: ['review-diff', 'Review diff'],
  Summary: ['summarize', 'Summarize'],
  Commit: ['commit', 'Commit'],
}

export function SessionCard({ session: s, selected, now, canAct, onSelect, onReview, onInject, onInterrupt }: Props) {
  const chip = CHIP[s.status]
  const claude = isClaudeSession(s)
  const buttons = claude || s.status === 'needsYou' ? BUTTONS[s.status] : []
  const tokens = s.tokensIn === undefined && s.tokensOut === undefined ? '—' : `${Math.round(((s.tokensIn ?? 0) + (s.tokensOut ?? 0)) / 1000)}k tokens`
  const metadata = [s.branch, fmtDuration(Math.max(0, now - s.startedAt)), claude ? tokens : s.model].filter(Boolean).join(' · ')
  const run = (label: string) => (label === 'Review request' ? onReview() : label === 'Interrupt' ? onInterrupt() : onInject(...SHORTCUTS[label]!))
  const gate = canAct ? {} : { disabled: true, title: 'View-only device' }
  return (
    <div className={`w s${selected ? ' sel' : ''}`} data-status={s.status} data-agent={s.agent ?? 'claude'} onClick={onSelect}>
      <div className="r">
        <span className="session-agent"><AgentIcon agent={s.agent} size={16} />{agentName(s.agent)}</span>
        <b title={s.cwd}>{s.project}</b>
        <span className="chip" style={chip.bg ? { background: chip.bg } : undefined}>
          {chip.text}
        </span>
      </div>
      <div className="m">{metadata}</div>
      <pre>{s.activity}</pre>
      {claude ? (
        <>
          <div className="r m">
            <span>Context</span>
            <span>{fmtPct(s.contextPct)}</span>
          </div>
          <div className="bar">
            <i style={{ width: `${s.contextPct ?? 0}%`, background: '#0a84ff' }} />
          </div>
        </>
      ) : (
        <div className="r m">
          <span>Last activity</span>
          <span>{fmtClock(s.lastEventAt)}</span>
        </div>
      )}
      {buttons.length > 0 && (
        <div className="g">
          {buttons.map((label) => (
            <button key={label} type="button" className={label === 'Review request' ? 'on' : 't'} {...gate} onClick={() => run(label)}>
              {label}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
