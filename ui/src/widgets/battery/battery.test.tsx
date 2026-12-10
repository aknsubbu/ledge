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

// While charging, `minutesRemaining` is the time until the battery is full.
test('battery.chargingShowsTimeToFull', () => {
  renderScreen(<Component />, {
    slices: { power: env({ percent: 80, source: 'ac', charging: true, minutesRemaining: 80 }) },
  })
  expect(screen.getByText('80%')).toBeTruthy()
  expect(screen.getByText('AC · 1:20 to full')).toBeTruthy()
})

test('battery.onBatteryShowsTimeLeft', () => {
  renderScreen(<Component />, {
    slices: { power: env({ percent: 78, source: 'battery', charging: false, minutesRemaining: 200 }) },
  })
  expect(screen.getByText('Battery · 3:20 left')).toBeTruthy()
})

test('battery.noPercentRendersDash', () => {
  renderScreen(<Component />, { slices: { power: env({ source: 'battery', charging: false }) } })
  expect(screen.getByText('—')).toBeTruthy()
  expect(screen.getByText('Battery', { selector: '.m' })).toBeTruthy()
})

test('battery.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { power: env(undefined, 'unavailable', 'Offline') } })
  expect(screen.getByText('Offline')).toBeTruthy()
})
