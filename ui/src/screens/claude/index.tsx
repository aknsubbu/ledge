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
import { useInject } from './useInject'

export default function Claude() {
  const claude = useSlice('claude')
  const usage = useSlice('usage')
  const canAct = useCanAct()
  const now = useNow()
  const [selId, setSelId] = useState<string>()
  const open = useApprovalModal((s) => s.open)
  const { templates, send } = useInject()

  return (
    <section id="claude" className="on">
      <LimitCard usage={usage.data} now={now} summary={claude.data && countSummary(claude.data.sessions)} />
      <StatusGate slice={claude}>
        {({ sessions, approvals }) => {
          const selected = selectSession(sessions, selId)
          const rank = (s: Session) => (s.status === 'needsYou' ? 1 : 0)
          const ordered = [...sessions].sort((a, b) => rank(b) - rank(a) || b.lastEventAt - a.lastEventAt)
          const review = (s: Session) => {
            const a = approvals.find((x) => x.sessionId === s.id && x.state === 'pending')
            if (a) open(a.id)
            else toast('No request to review')
          }
          return (
            <>
              <div className="three">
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
                {sessions.length === 0 && <div className="m">No active Claude sessions</div>}
              </div>
              <PromptStrip session={selected} canAct={canAct} />
            </>
          )
        }}
      </StatusGate>
    </section>
  )
}
