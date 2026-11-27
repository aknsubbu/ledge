import { StatusGate } from '../../components/StatusGate'
import { useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 2, 2, 1]
export const minSize: [number, number] = [1, 1]

export function Component() {
  const weather = useSlice('weather')
  const units = useSlice('settings').data?.units ?? 'F'
  return (
    <StatusGate slice={weather} label="Weather">
      {(d) => (
        <>
          <div className="l">Weather</div>
          <div className="mid">{`${Math.round(units === 'F' ? d.tempF : d.tempC)}°`}</div>
          <div className="m">{d.condition}</div>
        </>
      )}
    </StatusGate>
  )
}
