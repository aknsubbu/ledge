import { expect, test } from 'vitest'
import type { WeatherSlice } from '../../contract'
import { fmtCityClock, fmtHour, iconFor, rangeBar, skyGradient, skyPhase, stripSlots, weekdayShort } from './logic'

const T = 1795698000 // Thu 26 Nov 2026 13:00 UTC

test('labels use the city offset, not the device zone', () => {
  expect(fmtHour(T, 3600)).toBe('14')
  expect(fmtHour(T, -18000)).toBe('08')
  expect(fmtCityClock(T + 1740, -18000)).toBe('08:29')
  expect(weekdayShort(1795651200 + 82800, 7200)).toBe('Fri') // Thu 23:00 UTC is Friday in UTC+2
})

test('dusk and dawn only near sunset or sunrise with a clear-ish sky', () => {
  expect(skyPhase(0, true, 10_000 - 1800, 0, 10_000)).toBe('dusk')
  expect(skyPhase(3, true, 10_000 - 1800, 0, 10_000)).toBe('night')
  expect(skyPhase(0, true, 50_000 + 1800, 50_000, 90_000)).toBe('dawn')
  expect(skyPhase(0, false, 200_000, 0, 10_000)).toBe('night')
  expect(skyPhase(0, undefined, 200_000)).toBe('day')
})

test('sky colours follow the condition and phase', () => {
  expect(skyGradient(0, 'day')).toBe('linear-gradient(180deg,#2a7fd4,#5aa9ea)')
  expect(skyGradient(63, 'night')).toBe('linear-gradient(180deg,#19202a,#2c3644)')
  expect(skyGradient(95, 'day')).toBe(skyGradient(95, 'night'))
  expect(skyGradient(1, 'dusk')).toBe('linear-gradient(180deg,#2f3f72,#8b6688,#d68f6c)')
})

test('icons by code and daylight', () => {
  const got = [
    iconFor(0, true), iconFor(0, false), iconFor(2, false), iconFor(3, true), iconFor(45, true),
    iconFor(53, true), iconFor(81, true), iconFor(75, true), iconFor(95, true), iconFor(1234, true),
  ]
  expect(got).toEqual(['sun', 'moon', 'mooncloud', 'cloud', 'fog', 'drizzle', 'rain', 'snow', 'bolt', 'cloud'])
})

const base: WeatherSlice = { tempC: 5, tempF: 41, code: 2, condition: 'Partly cloudy', city: 'X', fetchedAt: T, utcOffsetSec: 0, isDay: true }
const hour = (n: number) => ({ time: T + n * 3600, tempC: n, tempF: 30 + n, code: 0, isDay: true })

test('the strip starts with Now and skips past hours', () => {
  const s = stripSlots({ ...base, hourly: [hour(-1), hour(1), hour(2)] }, 'F', T + 60, 6)
  expect(s.map((x) => [x.label, x.temp])).toEqual([
    ['Now', 41],
    ['14', 31],
    ['15', 32],
  ])
})

test('sunset is inserted in time order and counts toward the limit', () => {
  const s = stripSlots({ ...base, hourly: [hour(1), hour(2), hour(3)], sunset: T + 5400 }, 'C', T, 4)
  expect(s.map((x) => x.kind)).toEqual(['now', 'hour', 'sunset', 'hour'])
  expect(s[2]!.temp).toBeNull()
  expect(s[2]!.label).toBe('14:30')
})

test('no future hours means no strip', () => {
  expect(stripSlots(base, 'F', T, 6)).toEqual([])
  expect(stripSlots({ ...base, hourly: [hour(-3)] }, 'F', T, 6)).toEqual([])
})

test('range bar places a day inside the week range', () => {
  expect(rangeBar(2, 6, 0, 10)).toEqual({ left: 20, width: 40 })
  expect(rangeBar(5, 5, 5, 5)).toEqual({ left: 0, width: 100 })
})
