import { fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import { fmtClock } from '../../lib/format'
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
const ev = { id: 'e1', title: 'Standup', start: NOW + 600, end: NOW + 1500, allDay: false }

test('next.joinOnlyWithJoinUrl', () => {
  renderScreen(<Component />, { slices: { calendar: env({ next: ev, today: [ev] }) }, now: NOW })
  expect(screen.getByText('Standup')).toBeTruthy()
  expect(screen.getByText(fmtClock(NOW + 600))).toBeTruthy()
  expect(screen.queryByRole('button', { name: 'Join' })).toBeNull()
})

test('next.joinCallsCalendarJoin', async () => {
  const withUrl = { ...ev, joinUrl: 'https://zoom.us/j/1' }
  const { actCalls } = renderScreen(<Component />, {
    slices: { calendar: env({ next: withUrl, today: [withUrl] }) },
    now: NOW,
  })
  fireEvent.click(screen.getByRole('button', { name: 'Join' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'calendar.join', params: { eventId: 'e1' } }]))
})

test('next.emptyState', () => {
  renderScreen(<Component />, { slices: { calendar: env({ today: [] }) }, now: NOW })
  expect(screen.getByText('No more events today')).toBeTruthy()
})

test('next.deniedRendersGrantCalendarAccessAndRequests', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { calendar: env(undefined, 'denied') }, now: NOW })
  expect(screen.getByText('Grant Calendar access')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'calendars' } }]))
})
