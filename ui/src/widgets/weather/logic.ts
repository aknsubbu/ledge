import type { WeatherSlice } from '../../contract'

export type SkyPhase = 'day' | 'night' | 'dawn' | 'dusk'
export type IconName =
  | 'sun' | 'moon' | 'cloud' | 'suncloud' | 'mooncloud' | 'rain' | 'drizzle' | 'snow' | 'bolt' | 'fog' | 'sunset' | 'sunrise'

type Group = 'clear' | 'partly' | 'cloud' | 'fog' | 'drizzle' | 'rain' | 'snow' | 'storm'

// WMO weather codes, grouped the way the sky and icons need them.
function groupOf(code: number): Group {
  if (code === 0 || code === 1) return 'clear'
  if (code === 2) return 'partly'
  if (code === 45 || code === 48) return 'fog'
  if (code >= 51 && code <= 57) return 'drizzle'
  if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return 'rain'
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return 'snow'
  if (code >= 95 && code <= 99) return 'storm'
  return 'cloud'
}

const NEAR_SEC = 40 * 60

// Dawn and dusk colours only for a clear-ish sky; a cloudy dusk is already night, a cloudy dawn already day.
export function skyPhase(code: number, isDay: boolean | undefined, now: number, sunrise?: number, sunset?: number): SkyPhase {
  if (sunset !== undefined && Math.abs(now - sunset) <= NEAR_SEC) return code <= 2 ? 'dusk' : 'night'
  if (sunrise !== undefined && Math.abs(now - sunrise) <= NEAR_SEC) return code <= 2 ? 'dawn' : 'day'
  return isDay === false ? 'night' : 'day'
}

const SKY: Record<Group, { day: [string, string]; night: [string, string] }> = {
  clear: { day: ['#2a7fd4', '#5aa9ea'], night: ['#0a1430', '#1f2d57'] },
  partly: { day: ['#3f7fc0', '#7ba9d6'], night: ['#121a30', '#2a3554'] },
  cloud: { day: ['#5a6d82', '#8396aa'], night: ['#22272e', '#3a424c'] },
  fog: { day: ['#6f7880', '#959ca3'], night: ['#2a2e33', '#44494f'] },
  drizzle: { day: ['#425366', '#687a8e'], night: ['#19202a', '#2c3644'] },
  rain: { day: ['#425366', '#687a8e'], night: ['#19202a', '#2c3644'] },
  snow: { day: ['#6f86a2', '#9db0c6'], night: ['#273142', '#424e60'] },
  storm: { day: ['#262838', '#45475a'], night: ['#262838', '#45475a'] },
}

export function skyGradient(code: number, phase: SkyPhase): string {
  const stops =
    phase === 'dusk'
      ? ['#2f3f72', '#8b6688', '#d68f6c']
      : phase === 'dawn'
        ? ['#3b4a7a', '#a07a9c', '#f0b48a']
        : SKY[groupOf(code)][phase]
  return `linear-gradient(180deg,${stops.join(',')})`
}

export function iconFor(code: number, isDay: boolean): IconName {
  switch (groupOf(code)) {
    case 'clear':
      return isDay ? 'sun' : 'moon'
    case 'partly':
      return isDay ? 'suncloud' : 'mooncloud'
    case 'storm':
      return 'bolt'
    case 'cloud':
      return 'cloud'
    case 'fog':
      return 'fog'
    case 'drizzle':
      return 'drizzle'
    case 'rain':
      return 'rain'
    case 'snow':
      return 'snow'
  }
}

// The city's wall clock, read with getUTC*. Without an offset, fall back to the device's zone.
function cityDate(epoch: number, utcOffsetSec: number | undefined): Date {
  const offset = utcOffsetSec ?? -new Date(epoch * 1000).getTimezoneOffset() * 60
  return new Date((epoch + offset) * 1000)
}

const pad = (n: number) => String(n).padStart(2, '0')
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

export const fmtHour = (epoch: number, utcOffsetSec: number | undefined) => pad(cityDate(epoch, utcOffsetSec).getUTCHours())
export const fmtCityClock = (epoch: number, utcOffsetSec: number | undefined) => {
  const d = cityDate(epoch, utcOffsetSec)
  return `${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`
}
export const weekdayShort = (epoch: number, utcOffsetSec: number | undefined) =>
  WEEKDAYS[cityDate(epoch, utcOffsetSec).getUTCDay()]!

export type Slot = { key: number; label: string; icon: IconName; temp: number | null; kind: 'now' | 'hour' | 'sunset' | 'sunrise' }

// "Now", then the hours still to come with sunrise or sunset slotted in. No future hours means no strip.
export function stripSlots(d: WeatherSlice, units: 'C' | 'F', now: number, count: number): Slot[] {
  const hours = (d.hourly ?? []).filter((h) => h.time > now)
  const last = hours[hours.length - 1]
  if (!last) return []
  const degrees = (v: { tempC: number; tempF: number }) => Math.round(units === 'F' ? v.tempF : v.tempC)

  const later: Slot[] = hours.map((h) => ({
    key: h.time,
    label: fmtHour(h.time, d.utcOffsetSec),
    icon: iconFor(h.code, h.isDay),
    temp: degrees(h),
    kind: 'hour',
  }))
  for (const kind of ['sunrise', 'sunset'] as const) {
    const at = d[kind]
    if (at !== undefined && at > now && at <= last.time)
      later.push({ key: at, label: fmtCityClock(at, d.utcOffsetSec), icon: kind, temp: null, kind })
  }
  later.sort((a, b) => a.key - b.key)

  const first: Slot = { key: now, label: 'Now', icon: iconFor(d.code, d.isDay ?? true), temp: degrees(d), kind: 'now' }
  return [first, ...later].slice(0, count)
}

// Position of one day's low-to-high span inside the whole forecast's range, in percent.
export function rangeBar(lo: number, hi: number, min: number, max: number): { left: number; width: number } {
  const span = max - min
  if (span <= 0) return { left: 0, width: 100 }
  return { left: ((lo - min) / span) * 100, width: ((hi - lo) / span) * 100 }
}
