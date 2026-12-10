import { screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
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

// Local calendar date n days after the fixed "now", as YYYY-MM-DD.
function isoOffset(n: number): string {
  const d = new Date(NOW * 1000)
  d.setDate(d.getDate() + n)
  const p = (v: number) => String(v).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`
}

afterEach(() => vi.useRealTimers())

test.each([
  [12, ['12', 'days']],
  [1, ['1', 'day']],
  [0, ['Today']],
  [-1, ['—']],
])('countdown.daysAndEdgeCases(%i)', (n, texts) => {
  renderScreen(<Component />, {
    slices: { settings: env({ units: 'F', countdown: { label: 'Launch', date: isoOffset(n) } }) },
    now: NOW,
  })
  for (const text of texts) expect(screen.getByText(text)).toBeTruthy()
  expect(screen.getByText('Launch')).toBeTruthy()
})

test('countdown.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { settings: env(undefined, 'unavailable', 'Offline') }, now: NOW })
  expect(screen.getByText('Offline')).toBeTruthy()
})

test('with no countdown configured it says where to set one', () => {
  renderScreen(<Component />, { slices: { settings: env({ units: 'F' }) }, now: NOW })
  expect(screen.getByText('—')).toBeTruthy()
  expect(screen.getByText('Set a countdown in Settings')).toBeTruthy()
})
