import { act, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import type { RawEnvelope } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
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
  expect(screen.getByText('Settings → Countdown')).toBeTruthy()
})

test('points paired devices to the Mac for setup', () => {
  renderScreen(<Component />, { slices: { settings: env({}), appinfo: fx('appinfo', 'lan-view') } })
  expect(screen.getByText('Set in Ledge on Mac')).toBeTruthy()
})

test('rolls over at midnight with Home left open', () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date(2032, 1, 28, 23, 59, 30))
  renderScreen(<Component />, { slices: { settings: env({ countdown: { label: 'Trip', date: '2032-02-29' } }) } })
  expect(screen.getByText('1')).toBeTruthy()
  act(() => vi.advanceTimersByTime(60_000))
  expect(screen.getByText('Today')).toBeTruthy()
})
