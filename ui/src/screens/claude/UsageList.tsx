import { AgentIcon } from '../../components/AgentIcon'
import type { AgentUsage } from '../../contract'
import { AGENT_NAMES } from '../../lib/agents'
import { fmtClock, fmtPct } from '../../lib/format'

const STALE_AS_OF_SEC = 900

/** Compact list of non-Claude agent usage rows and their quota windows. */
export function UsageList({ agents, now }: { agents: AgentUsage[] | undefined; now: number }) {
  const rows = agents?.filter((a) => a.agent !== 'claude') ?? []
  if (rows.length === 0) return null

  return (
    <div className="w usage-list">
      {rows.map((a) => {
        const stale = a.asOf !== undefined && now - a.asOf > STALE_AS_OF_SEC
        return (
          <div key={a.agent} className="usage-row" data-agent={a.agent}>
            <b className="usage-agent"><AgentIcon agent={a.agent} />{AGENT_NAMES[a.agent]}</b>
            <div className="usage-windows">
              {a.windows.length === 0 ? (
                <span className="m">Couldn&apos;t read usage</span>
              ) : (
                a.windows.map((w, i) => (
                  <span key={`${w.label}-${i}`} className="agent-win">
                    <span className="agent-win-label m">{w.label}</span>{' '}
                    <b className="agent-win-pct">{fmtPct(w.usedPct)}</b>
                  </span>
                ))
              )}
            </div>
            {stale && <span className="m usage-asof">{`as of ${fmtClock(a.asOf)}`}</span>}
          </div>
        )
      })}
    </div>
  )
}
