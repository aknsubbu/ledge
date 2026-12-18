import { StatusGate } from '../../components/StatusGate'
import { agentName } from '../../lib/agents'
import { fmtClock, fmtPct } from '../../lib/format'
import type { ScreenName } from '../../screens'
import { CHIP } from '../../screens/claude/logic'
import { useNow } from '../../screens/day/useNow'
import { useSlice } from '../../store/store'
import { Gauge } from '../shared/Gauge'
import { sizeOf, type Size } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './claude.css'

export const defaultRect: Rect = [3, 1, 3, 1]
export const minSize: [number, number] = [2, 1]
export const go: ScreenName = 'claude'

const ROWS: Record<Size, number> = { s: 0, m: 0, w: 3, t: 4, l: 4, xl: 5 }

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const claude = useSlice('claude')
  const usage = useSlice('usage')
  const now = useNow(30_000)
  const size = sizeOf(rect)
  const five = usage.data?.fiveHour
  const week = usage.data?.sevenDay
  // A window past its reset says nothing about the current one.
  const fiveLive = five && now < five.resetsAt ? five : undefined
  const weekLive = week && now < week.resetsAt ? week : undefined
  const meta = [fiveLive && `Resets ${fmtClock(fiveLive.resetsAt)}`, weekLive && `weekly ${fmtPct(weekLive.usedPct)}`]
    .filter(Boolean)
    .join(' · ')
  return (
    <StatusGate slice={claude} label="AI sessions" variant="widget">
      {(d) => {
        const hasCodex = d.sessions.some((s) => s.agent === 'codex')
        const waiting = d.sessions.filter((s) => s.status === 'needsYou').length
        const ordered = [...d.sessions].sort(
          (a, b) => Number(b.status === 'needsYou') - Number(a.status === 'needsYou') || b.lastEventAt - a.lastEventAt,
        )
        const rows = ordered.slice(0, ROWS[size])
        return (
          <div className="wg wg-claude" data-size={size}>
            <div className="cl-rings">
              <Gauge pct={fiveLive?.usedPct ?? null} color="var(--claude)">
                <b>{fmtPct(fiveLive?.usedPct)}</b>
                <span>{hasCodex ? 'Claude 5h' : '5-hour limit'}</span>
              </Gauge>
              {size === 'xl' && <Gauge className="cl-week" pct={weekLive?.usedPct ?? null} color="var(--purple)" />}
            </div>
            <div className="cl-main">
              <div className="cl-brand">{hasCodex ? 'AI sessions' : '✳ Claude'}</div>
              <div className={waiting ? 'cl-head waiting' : 'cl-head'}>
                {waiting === 0 ? 'All quiet' : waiting === 1 ? '1 needs you' : `${waiting} need you`}
              </div>
              {size === 'xl' && ordered[0] && <div className="cl-activity ell">{`${agentName(ordered[0].agent)} · ${ordered[0].project} · ${ordered[0].activity}`}</div>}
              <div className="cl-meta">{hasCodex && 'Claude · '}{meta || 'not reported'}</div>
            </div>
            {rows.length > 0 && (
              <div className="cl-list">
                {rows.map((s) => (
                  <div className="cl-row" key={s.id}>
                    <i className="cl-dot" data-status={s.status} />
                    <b className="ell">
                      {hasCodex && <small>{agentName(s.agent)}</small>}
                      {s.project}
                    </b>
                    <span>{CHIP[s.status].text}</span>
                  </div>
                ))}
              </div>
            )}
          </div>
        )
      }}
    </StatusGate>
  )
}
