import { StatusGate } from '../../components/StatusGate'
import type { ScreenName } from '../../screens'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [2, 2, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'day'

export function Component() {
  const reminders = useSlice('reminders')
  return (
    <StatusGate slice={reminders} kind="reminders" label="Tasks">
      {(d) => (
        <>
          <div className="l">Tasks</div>
          <div className="mid">{d.openCount}</div>
          <div className="m">left today</div>
        </>
      )}
    </StatusGate>
  )
}
