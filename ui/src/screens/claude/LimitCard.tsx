import type { UsageSlice } from '../../contract'
import { fmtPct } from '../../lib/format'
import { limitView } from './logic'

export function LimitCard({ usage, now, summary }: { usage: UsageSlice | undefined; now: number; summary?: string }) {
  const v = limitView(usage, now)
  return (
    <div className="w lim">
      <div className="ring" style={{ '--p': v.pct ?? 0 } as React.CSSProperties}>
        <div>
          <b>{fmtPct(v.pct)}</b>
          <span className="m">used</span>
        </div>
      </div>
      <div className="col">
        <div className="l">5-hour limit</div>
        <div className="mid">Resets in {v.resetsIn ?? '—'}</div>
        <div className="m">{v.at ? `at ${v.at}` : (v.hint ?? '—')}</div>
        {v.asOf && <div className="m">{v.asOf}</div>}
      </div>
      <div className="col grow">
        <div className="r">
          <span>Weekly limit</span>
          <span className="m">{fmtPct(v.weeklyPct)}</span>
        </div>
        <div className="bar">
          <i style={{ width: `${v.weeklyPct ?? 0}%`, background: '#bf5af2' }} />
        </div>
        {summary && <div className="lim-summary">{summary}</div>}
      </div>
    </div>
  )
}
