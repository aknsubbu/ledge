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
const session = (id: string, status: string) => ({
  id,
  terminal: 'terminalApp',
  canInject: true,
  cwd: '/p',
  project: 'p',
  startedAt: NOW,
  lastEventAt: NOW,
  status,
  activity: 'x',
})

test('claude.waitingCountAndAllQuiet', () => {
  renderScreen(<Component />, {
    slices: {
      claude: env({ sessions: [session('a', 'needsYou'), session('b', 'needsYou'), session('c', 'working')], approvals: [] }),
    },
    now: NOW,
  })
  expect(screen.getByText('2 waiting')).toBeTruthy()
})

test('claude.allQuietWhenNothingWaiting', () => {
  renderScreen(<Component />, { slices: { claude: env({ sessions: [session('c', 'working')], approvals: [] }) }, now: NOW })
  expect(screen.getByText('All quiet')).toBeTruthy()
})

test('claude.limitDashWhenMissing', () => {
  renderScreen(<Component />, {
    slices: { claude: env({ sessions: [], approvals: [] }), usage: env({ source: 'none' }) },
    now: NOW,
  })
  expect(screen.getByText('5-hour limit —')).toBeTruthy()
})

test('claude.limitShowsPercentWhenReported', () => {
  renderScreen(<Component />, {
    slices: {
      claude: env({ sessions: [], approvals: [] }),
      usage: env({ source: 'statusline', fiveHour: { usedPct: 38, resetsAt: NOW + 8040 } }),
    },
    now: NOW,
  })
  expect(screen.getByText('5-hour limit 38% used')).toBeTruthy()
})

test('claude.unavailableRendersGateMessage', () => {
  renderScreen(<Component />, { slices: { claude: env(undefined, 'unavailable', 'Offline') }, now: NOW })
  expect(screen.getByText('Offline')).toBeTruthy()
})
