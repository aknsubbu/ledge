import { screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { RawEnvelope } from '../../store/types'
import { renderScreen } from '../../test/harness'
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
