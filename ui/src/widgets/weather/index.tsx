import { StatusGate } from '../../components/StatusGate'
import type { WeatherSlice } from '../../contract'
import { fmtClock } from '../../lib/format'
import { useNow } from '../../screens/day/useNow'
import { useSlice } from '../../store/store'
import { sizeOf, type Size } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import { WeatherIcon } from './icons'
import { fmtCityClock, iconFor, rangeBar, skyGradient, skyPhase, stripSlots, weekdayShort } from './logic'
import './weather.css'

export const defaultRect: Rect = [0, 2, 2, 1]
export const minSize: [number, number] = [1, 1]

const SLOTS: Record<Size, number> = { s: 0, m: 6, w: 8, t: 0, l: 6, xl: 6 }
const DAYS: Record<Size, number> = { s: 0, m: 0, w: 0, t: 4, l: 5, xl: 5 }

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const weather = useSlice('weather')
  const units = useSlice('settings').data?.units ?? 'F'
  const now = useNow(60_000) // past hours drop off the strip
  const size = sizeOf(rect)
  const fetchedAt = weather.data?.fetchedAt
  return (
    <StatusGate
      slice={weather}
      label="Weather"
      variant="widget"
      unavailable={(message) => (
        <div className="wg wg-weather wx-off" data-size={size}>
          <div className="wx-t">--°</div>
          <div className="wx-note">{message}</div>
          {fetchedAt !== undefined && <div className="wx-note dim">Updated {fmtClock(fetchedAt)}</div>}
        </div>
      )}
    >
      {(d) => <Forecast d={d} units={units} now={now} size={size} />}
    </StatusGate>
  )
}

function Forecast({ d, units, now, size }: { d: WeatherSlice; units: 'C' | 'F'; now: number; size: Size }) {
  const f = units === 'F'
  const deg = (c: number, fahrenheit: number) => Math.round(f ? fahrenheit : c)
  const high = f ? d.hiF : d.hiC
  const low = f ? d.loF : d.loC
  const highLow = high !== undefined && low !== undefined ? `H:${Math.round(high)}° L:${Math.round(low)}°` : null
  const isDay = d.isDay ?? true
  const icon = iconFor(d.code, isDay)
  const sky = skyGradient(d.code, skyPhase(d.code, d.isDay, now, d.sunrise, d.sunset))

  const slots = SLOTS[size] ? stripSlots(d, units, now, SLOTS[size]) : []
  const days = (d.daily ?? []).filter((x) => x.day + 86_400 > now).slice(0, DAYS[size])
  const min = Math.min(...days.map((x) => (f ? x.loF : x.loC)))
  const max = Math.max(...days.map((x) => (f ? x.hiF : x.hiC)))

  const nextSun =
    d.sunrise !== undefined && d.sunrise > now
      ? `Sunrise ${fmtCityClock(d.sunrise, d.utcOffsetSec)}`
      : d.sunset !== undefined && d.sunset > now
        ? `Sunset ${fmtCityClock(d.sunset, d.utcOffsetSec)}`
        : null

  return (
    <div className="wg wg-weather" data-size={size} style={{ background: sky }}>
      <div className="wx-top">
        <div className="wx-main">
          <div className="wx-city ell">{d.city}</div>
          <div className="wx-t">{`${deg(d.tempC, d.tempF)}°`}</div>
        </div>
        <div className="wx-cond">
          <WeatherIcon name={icon} />
          <div className="wx-words">{d.condition}</div>
          {highLow && <div className="wx-hl">{highLow}</div>}
          {size === 'w' && nextSun && <div className="wx-sun">{nextSun}</div>}
        </div>
      </div>

      {slots.length > 0 && (
        <div className="wx-strip">
          {slots.map((s) => (
            <div className="wx-slot" key={`${s.kind}-${s.key}`}>
              <small>{s.label}</small>
              <WeatherIcon name={s.icon} />
              <span>{s.temp === null ? (s.kind === 'sunset' ? 'Set' : 'Rise') : `${s.temp}°`}</span>
            </div>
          ))}
        </div>
      )}

      {days.length > 0 && (
        <div className="wx-days">
          {days.map((x, i) => {
            const lo = f ? x.loF : x.loC
            const hi = f ? x.hiF : x.hiC
            const bar = rangeBar(lo, hi, min, max)
            return (
              <div className="wx-day" key={x.day}>
                <span>{i === 0 ? 'Today' : weekdayShort(x.day, d.utcOffsetSec)}</span>
                <WeatherIcon name={iconFor(x.code, true)} />
                <span className="lo">{`${Math.round(lo)}°`}</span>
                <span className="rng">
                  <i style={{ left: `${bar.left}%`, width: `${bar.width}%` }} />
                </span>
                <span className="hi">{`${Math.round(hi)}°`}</span>
              </div>
            )
          })}
        </div>
      )}
    </div>
  )
}
