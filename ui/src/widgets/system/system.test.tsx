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

test('system.cpuPercent', () => {
  renderScreen(<Component />, { slices: { system: env({ cpu: { pct: 34, perCore: [] } }) } })
  expect(screen.getByText('34%')).toBeTruthy()
  expect(screen.getByText('CPU')).toBeTruthy()
})

test('system.loadingRendersGate', () => {
  renderScreen(<Component />)
  expect(screen.getByTestId('gate-loading')).toBeTruthy()
})

test('system.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { system: env(undefined, 'unavailable', 'Offline') } })
  expect(screen.getByText('Offline')).toBeTruthy()
})
