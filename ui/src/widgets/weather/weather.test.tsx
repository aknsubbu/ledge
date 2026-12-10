import { screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { WeatherSlice } from '../../contract'
import type { RawEnvelope } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
import type { Rect } from '../types'
import { Component } from './index'

const NOW = 1_800_000_000
const env = (data: unknown, status: RawEnvelope['status'] = 'ok', message?: string): RawEnvelope => ({
  rev: 1,
  status,
  message,
  updatedAt: NOW,
  data,
})
const weather = { tempC: 20, tempF: 68, condition: 'Cloudy', code: 3, city: 'Sydney', fetchedAt: NOW }

test('weather.unitsFromSettings', () => {
  renderScreen(<Component />, { slices: { weather: env(weather), settings: env({ units: 'C' }) } })
  expect(screen.getByText('20°')).toBeTruthy()
  expect(screen.getByText('Cloudy')).toBeTruthy()
})

test('weather.fahrenheitFromSettings', () => {
  renderScreen(<Component />, { slices: { weather: env(weather), settings: env({ units: 'F' }) } })
  expect(screen.getByText('68°')).toBeTruthy()
})

test('weather.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { weather: env(undefined, 'unavailable', 'Offline') } })
  expect(screen.getByText('Offline')).toBeTruthy()
})

const rich = fx('weather').data as WeatherSlice // the forecast fixture
const show = (rect: Rect, data: unknown = rich) =>
  renderScreen(<Component rect={rect} />, { slices: { weather: env(data), settings: env({ units: 'C' }) }, now: rich.fetchedAt })

test('1x1 shows the city with no strip or day rows', () => {
  show([0, 0, 1, 1])
  expect(screen.getByText(rich.city)).toBeTruthy()
  expect(document.querySelector('.wx-strip')).toBeNull()
  expect(document.querySelector('.wx-days')).toBeNull()
})

test('2x1 shows high and low and six slots', () => {
  show([0, 0, 2, 1])
  expect(screen.getByText('H:16° L:8°')).toBeTruthy()
  expect(document.querySelectorAll('.wx-slot')).toHaveLength(6)
})

test('3x1 shows the next sunset in the city time and eight slots', () => {
  show([0, 0, 3, 1])
  expect(screen.getByText('Sunset 16:30')).toBeTruthy()
  expect(document.querySelectorAll('.wx-slot')).toHaveLength(8)
})

test('3x2 shows the strip and five days, today first', () => {
  show([0, 0, 3, 2])
  expect(document.querySelector('.wx-strip')).toBeTruthy()
  expect(document.querySelectorAll('.wx-day')).toHaveLength(5)
  expect(screen.getByText('Today')).toBeTruthy()
})

test('1x2 shows four days and no strip', () => {
  show([0, 0, 1, 2])
  expect(document.querySelector('.wx-strip')).toBeNull()
  expect(document.querySelectorAll('.wx-day')).toHaveLength(4)
})

test('current values only: no strip, no high/low, no zeros', () => {
  show([0, 0, 3, 2], weather)
  expect(screen.getByText('20°')).toBeTruthy()
  expect(document.querySelector('.wx-strip')).toBeNull()
  expect(document.querySelector('.wx-days')).toBeNull()
  expect(document.body.textContent).not.toMatch(/H:|(^|\D)0°/)
})

test('a forecast that is entirely in the past is hidden', () => {
  renderScreen(<Component rect={[0, 0, 3, 2]} />, { slices: { weather: env(rich) }, now: rich.fetchedAt + 10 * 86400 })
  expect(document.querySelector('.wx-strip')).toBeNull()
  expect(document.querySelector('.wx-days')).toBeNull()
})

test('unavailable shows dashes and the reason', () => {
  renderScreen(<Component />, { slices: { weather: env(undefined, 'unavailable', 'Offline') } })
  expect(screen.getByText('--°')).toBeTruthy()
  expect(screen.getByText('Offline')).toBeTruthy()
})
