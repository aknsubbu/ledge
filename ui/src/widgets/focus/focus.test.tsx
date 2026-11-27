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

afterEach(() => vi.useRealTimers())

test('focus.showsRemainingFromTimerSlice', () => {
  renderScreen(<Component />, {
    slices: { timer: env({ state: 'running', durationSec: 1500, endsAt: NOW + 600 }) },
    now: NOW,
  })
  expect(screen.getByText('10:00')).toBeTruthy()
  expect(screen.getByText('remaining')).toBeTruthy()
})

test('focus.idleShowsTapToStart', () => {
  renderScreen(<Component />, { slices: { timer: env({ state: 'idle', durationSec: 1500 }) }, now: NOW })
  expect(screen.getByText('25:00')).toBeTruthy()
  expect(screen.getByText('tap to start')).toBeTruthy()
})

test('focus.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { timer: env(undefined, 'unavailable', 'Offline') }, now: NOW })
  expect(screen.getByText('Offline')).toBeTruthy()
})
