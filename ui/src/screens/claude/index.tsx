import { useState } from 'react'
import type { Session } from '../../contract'
import { useApprovalModal } from '../../components/approval/useApprovalModal'
import { useNow } from '../../components/approval/useNow'
import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'
import './claude.css'
import { LimitCard } from './LimitCard'
import { countSummary, selectSession } from './logic'
import { PromptStrip } from './PromptStrip'
import { SessionCard } from './SessionCard'
import { UsageList } from './UsageList'
import { useInject } from './useInject'
import { WaitingList } from './WaitingList'

export default function Claude() {
  const claude = useSlice('claude')
  const usage = useSlice('usage')
  const canAct = useCanAct()
  const now = useNow()
  const [selId, setSelId] = useState<string>()
  const open = useApprovalModal((s) => s.open)
  const { templates, send } = useInject()

  const claudeData = claude.status === 'ok' ? claude.data : undefined
  const selected = claudeData ? selectSession(claudeData.sessions, selId) : undefined

  return (
    <section id="claude" className="on">
      <div className="claude-scroll">
        <WaitingList approvals={claude.data?.approvals ?? []} />
        <LimitCard usage={usage.data} now={now} />
        <UsageList agents={usage.data?.agents} now={now} />
        <StatusGate slice={claude}>
          {({ sessions, approvals }) => {
            const rank = (s: Session) => (s.status === 'needsYou' ? 1 : 0)
            const ordered = [...sessions].sort((a, b) => rank(b) - rank(a) || b.lastEventAt - a.lastEventAt)
            const review = (s: Session) => {
              const a = approvals.find((x) => x.sessionId === s.id && x.state === 'pending')
              if (a) open(a.id)
              else toast('No request to review')
            }
            return (
              <div className="three">
                <div className="r session-summary">
                  <h2>Live sessions</h2>
                  <span className="m">{countSummary(sessions)}</span>
                </div>
                {ordered.map((s) => (
                  <SessionCard
                    key={s.id}
                    session={s}
                    selected={s.id === selected?.id}
                    now={now}
                    canAct={canAct}
                    onSelect={() => setSelId(s.id)}
                    onReview={() => review(s)}
                    onInject={(id, defaultLabel) => {
                      const template = templates.find((t) => t.id === id) ?? templates.find((t) => t.label === defaultLabel)
                      if (template) void send(s, template)
                      else toast('No template configured for this shortcut')
                    }}
                    onInterrupt={() => void act('claude.interrupt', { sessionId: s.id })}
                  />
                ))}
                {sessions.length === 0 && <div className="m session-empty">No active Claude or Codex sessions</div>}
              </div>
            )
          }}
        </StatusGate>
      </div>
      {selected && <PromptStrip session={selected} canAct={canAct} />}
    </section>
  )
}
