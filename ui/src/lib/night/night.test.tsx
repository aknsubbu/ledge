import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { act as rtlAct, fireEvent, screen } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { ThisDevice } from '../../screens/settings/ipad/ThisDevice'
import { useStore } from '../../store/store'
import { fx, renderScreen } from '../../test/harness'
import { nightOn, setNightOn, sunIsDown } from './night'
import { NightRuntime } from './NightRuntime'

const HOUR = 3600
const MIDNIGHT = 1_800_000_000 - (1_800_000_000 % 86_400)
const at = (hours: number) => MIDNIGHT + hours * HOUR
const SUNRISE = at(7)
const SUNSET = at(16.5)
const lit = () => !document.documentElement.classList.contains('night')

function weather(data: Record<string, unknown> = {}) {
  const slice = fx('weather')
  Object.assign(slice.data as object, { sunrise: SUNRISE, sunset: SUNSET }, data)
  return slice
}

const onTheIPad = () => ({
  ...fx('appinfo'),
  data: { ...(fx('appinfo').data as object), client: { kind: 'lan', scope: 'control' } },
})

beforeEach(() => setNightOn(true))
afterEach(() => vi.useRealTimers())

test.each([
  [6, true],
  [7, false],
  [12, false],
  [16.4, false],
  [16.5, true],
  [23, true],
  [24 + 6, true],
  [24 + 12, false],
  [72 + 23, true],
  [-24 + 12, false],
])('at %s hours the sun is down: %s', (hours, down) => {
  expect(sunIsDown(at(hours), SUNRISE, SUNSET)).toBe(down)
})

test('the screen is tinted after sunset and not before', () => {
  renderScreen(<NightRuntime />, { slices: { appinfo: onTheIPad(), weather: weather() } as never, now: at(12) })
  expect(lit()).toBe(true)
})

test('it turns on by itself when the sun sets', async () => {
  vi.useFakeTimers()
  vi.setSystemTime((at(16.5) - 10) * 1000)
  renderScreen(<NightRuntime />, { slices: { appinfo: onTheIPad(), weather: weather() } as never })
  expect(lit()).toBe(true)
  await rtlAct(() => vi.advanceTimersByTimeAsync(31_000))
  expect(lit()).toBe(false)
})

test('the switch turns it off at once and is remembered', async () => {
  renderScreen(
    <>
      <NightRuntime />
      <ThisDevice />
    </>,
    { slices: { appinfo: onTheIPad(), weather: weather() } as never, now: at(23) },
  )
  expect(lit()).toBe(false)
  const toggle = screen.getByRole('switch', { name: 'Red tint at night' }) as HTMLInputElement
  expect(toggle.checked).toBe(true)
  await rtlAct(() => fireEvent.click(toggle))
  expect(lit()).toBe(true)
  expect(nightOn()).toBe(false)
})

test('nothing is tinted until the switch is turned on', async () => {
  localStorage.clear()
  renderScreen(
    <>
      <NightRuntime />
      <ThisDevice />
    </>,
    { slices: { appinfo: onTheIPad(), weather: weather() } as never, now: at(23) },
  )
  expect(lit()).toBe(true)
  const toggle = screen.getByRole('switch', { name: 'Red tint at night' }) as HTMLInputElement
  expect(toggle.checked).toBe(false)
  await rtlAct(() => fireEvent.click(toggle))
  expect(lit()).toBe(false)
})

test.each([{ sunrise: undefined }, { sunset: undefined }])('without both sun times nothing is tinted', (missing) => {
  renderScreen(<NightRuntime />, { slices: { appinfo: onTheIPad(), weather: weather(missing) } as never, now: at(23) })
  expect(lit()).toBe(true)
})

// A restart of the Mac app leaves the weather empty until it has fetched again.
test('the tint stays while the weather is briefly missing', async () => {
  renderScreen(<NightRuntime />, { slices: { appinfo: onTheIPad(), weather: weather() } as never, now: at(23) })
  await rtlAct(() => useStore.setState({ slices: {} }))
  expect(lit()).toBe(false)
})

// The switch is offered to paired devices only, so nothing else may be tinted.
test('a browser that is not a paired device is left alone', () => {
  renderScreen(<NightRuntime />, { slices: { appinfo: fx('appinfo'), weather: weather() } as never, now: at(23) })
  expect(lit()).toBe(true)
})

// The filter in apple.css lists what it covers; anything left out glows at night.
test('everything that floats over the screens is tinted too', () => {
  const css = readFileSync(resolve(process.cwd(), 'src/styles/apple.css'), 'utf8')
  for (const selector of ['.night #ap', '.night .req-banner', '.night #toast', '.night .pwa-disconnect']) expect(css).toContain(selector)
})
