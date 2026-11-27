import { StatusGate } from '../../components/StatusGate'
import { fmtPct } from '../../lib/format'
import type { ScreenName } from '../../screens'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 0, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'dev'

export function Component() {
  const system = useSlice('system')
  return (
    <StatusGate slice={system} label="System">
      {(d) => (
        <>
          <div className="l">System</div>
          <div className="mid">{fmtPct(d.cpu.pct)}</div>
          <div className="m">CPU</div>
        </>
      )}
    </StatusGate>
  )
}
