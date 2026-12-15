import { fireEvent, screen, waitFor } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { fmtClock } from '../../lib/format'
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

afterEach(() => vi.useRealTimers())

test('focus.showsRemainingFromTimerSlice', () => {
  renderScreen(<Component />, {
    slices: { timer: env({ state: 'running', durationSec: 1500, endsAt: NOW + 600 }) },
    now: NOW,
  })
  expect(screen.getByText('10:00')).toBeTruthy()
  expect(screen.getByText(`Ends ${fmtClock(NOW + 600)}`)).toBeTruthy()
})

test('focus.idleShowsReady', () => {
  renderScreen(<Component />, { slices: { timer: env({ state: 'idle', durationSec: 1500 }) }, now: NOW })
  expect(screen.getByText('25:00')).toBeTruthy()
  expect(screen.getByText('Ready')).toBeTruthy()
})

test('focus.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { timer: env(undefined, 'unavailable', 'Offline') }, now: NOW })
  expect(screen.getByText('Offline')).toBeTruthy()
})

const timer = (state: string) => ({
  state,
  durationSec: 1500,
  ...(state === 'running' ? { endsAt: NOW + 600 } : {}),
  ...(state === 'paused' ? { pausedRemainingSec: 600 } : {}),
})

test.each([
  ['idle', 'Start', 'timer.start'],
  ['running', 'Pause', 'timer.pause'],
  ['paused', 'Start', 'timer.start'],
])('%s: the %s button sends %s', async (state, label, action) => {
  const { actCalls } = renderScreen(<Component />, { slices: { timer: env(timer(state)) }, now: NOW })
  fireEvent.click(screen.getByRole('button', { name: label }))
  await waitFor(() => expect(actCalls.map((c) => c.name)).toEqual([action]))
})

test('reset sends timer.reset', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { timer: env(timer('paused')) }, now: NOW })
  fireEvent.click(screen.getByRole('button', { name: 'Reset' }))
  await waitFor(() => expect(actCalls.map((c) => c.name)).toEqual(['timer.reset']))
})

test('1x1 has no start or reset buttons', () => {
  renderScreen(<Component rect={[0, 0, 1, 1]} />, { slices: { timer: env(timer('idle')) }, now: NOW })
  expect(screen.getByText('25:00')).toBeTruthy()
  expect(screen.queryByRole('button', { name: /Start|Reset/ })).toBeNull()
})

test.each([
  [15, 25],
  [25, 45],
  [45, 60],
  [60, 15],
  [30, 45],
])('1x1 tap moves the length from %i to %i minutes without starting', (from, to) => {
  const data = { ...timer('idle'), durationSec: from * 60 }
  const { actCalls } = renderScreen(<Component rect={[0, 0, 1, 1]} />, { slices: { timer: env(data) } })
  fireEvent.click(screen.getByRole('button', { name: `Focus length: ${from} min` }))
  expect(actCalls).toEqual([{ name: 'timer.reset', params: { durationSec: to * 60 } }])
})

test('the large time is the length control, with no separate pill', () => {
  renderScreen(<Component rect={[0, 0, 1, 1]} />, { slices: { timer: env(timer('idle')) }, now: NOW })
  expect(screen.getByRole('button', { name: 'Focus length: 25 min' }).textContent).toBe('25:00')
  expect(screen.queryByText('25 min')).toBeNull()
})

test.each(['running', 'paused'])('the time is not tappable while %s', (state) => {
  renderScreen(<Component rect={[0, 0, 1, 1]} />, { slices: { timer: env(timer(state)) }, now: NOW })
  expect(screen.queryByRole('button', { name: /Focus length/ })).toBeNull()
})

test('view-only disables both buttons', () => {
  renderScreen(<Component />, { slices: { timer: env(timer('idle')), appinfo: fx('appinfo', 'lan-view') }, now: NOW })
  const buttons = screen.getAllByRole('button') as HTMLButtonElement[]
  expect(buttons.map((b) => [b.disabled, b.title])).toEqual([
    [true, 'View-only device'],
    [true, 'View-only device'],
  ])
})
