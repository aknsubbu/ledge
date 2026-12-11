import type { Session } from '../../contract'
import { fmtDuration, fmtPct } from '../../lib/format'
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
  const tokens = s.tokensIn === undefined && s.tokensOut === undefined ? '—' : `${Math.round(((s.tokensIn ?? 0) + (s.tokensOut ?? 0)) / 1000)}k tokens`
  const run = (label: string) => (label === 'Review request' ? onReview() : label === 'Interrupt' ? onInterrupt() : onInject(...SHORTCUTS[label]!))
  const gate = canAct ? {} : { disabled: true, title: 'View-only device' }
  return (
    <div className={`w s${selected ? ' sel' : ''}`} data-status={s.status} onClick={onSelect}>
      <div className="r">
        <b>{s.project}</b>
        <span className="chip" style={chip.bg ? { background: chip.bg } : undefined}>
          {chip.text}
        </span>
      </div>
      <div className="m">{`${s.branch ?? '—'} · ${fmtDuration(now - s.startedAt)} · ${tokens}`}</div>
      <pre>{s.activity}</pre>
      <div className="r m">
        <span>Context</span>
        <span>{fmtPct(s.contextPct)}</span>
      </div>
      <div className="bar">
        <i style={{ width: `${s.contextPct ?? 0}%`, background: '#0a84ff' }} />
      </div>
      {BUTTONS[s.status].length > 0 && (
        <div className="g">
          {BUTTONS[s.status].map((label) => (
            <button key={label} type="button" className={label === 'Review request' ? 'on' : 't'} {...gate} onClick={() => run(label)}>
              {label}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
