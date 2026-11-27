import { fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { RawEnvelope } from '../../store/types'
import { renderScreen } from '../../test/harness'
import { Component } from './index'

const NOW = 1_800_000_000
const env = (data: unknown, status: RawEnvelope['status'] = 'ok'): RawEnvelope => ({
  rev: 1,
  status,
  updatedAt: NOW,
  data,
})

test('tasks.openCount', () => {
  renderScreen(<Component />, { slices: { reminders: env({ openCount: 4, today: [] }) } })
  expect(screen.getByText('4')).toBeTruthy()
  expect(screen.getByText('left today')).toBeTruthy()
})

test('tasks.deniedRendersGrantRemindersAndRequests', async () => {
  const { actCalls } = renderScreen(<Component />, { slices: { reminders: env(undefined, 'denied') } })
  expect(screen.getByText('Grant Reminders access')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'reminders' } }]))
})
