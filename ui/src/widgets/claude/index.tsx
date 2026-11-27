import { StatusGate } from '../../components/StatusGate'
import { fmtPct } from '../../lib/format'
import type { ScreenName } from '../../screens'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [3, 1, 3, 1]
export const minSize: [number, number] = [2, 1]
export const go: ScreenName = 'claude'

export function Component() {
  const claude = useSlice('claude')
  const usage = useSlice('usage')
  const fh = usage.data?.fiveHour
  const live = fh !== undefined && Math.floor(Date.now() / 1000) < fh.resetsAt
  const limit = live ? `5-hour limit ${fmtPct(fh.usedPct)} used` : `5-hour limit ${fmtPct(null)}`
  return (
    <StatusGate slice={claude} label="Claude">
      {(d) => {
        const waiting = d.sessions.filter((s) => s.status === 'needsYou').length
        return (
          <>
            <div className="mid" style={waiting ? { color: '#ff9f0a' } : undefined}>
              {waiting ? `${waiting} waiting` : 'All quiet'}
            </div>
            <div className="m">{limit}</div>
          </>
        )
      }}
    </StatusGate>
  )
}
