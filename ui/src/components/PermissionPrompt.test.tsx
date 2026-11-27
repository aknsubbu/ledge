import { fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { RawEnvelope } from '../store/types'
import { renderScreen } from '../test/harness'
import { PermissionPrompt } from './PermissionPrompt'

const perm = (state: string): RawEnvelope => ({
  rev: 1,
  status: 'ok',
  updatedAt: 1,
  data: { items: [{ kind: 'calendars', state }] },
})

test('notDeterminedShowsGrantAccessCallsRequest', async () => {
  const { actCalls } = renderScreen(<PermissionPrompt kind="calendars" />, {
    slices: { permissions: perm('notDetermined') },
  })
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'calendars' } }]))
})

test('deniedShowsOpenSettingsCallsOpenSettings', async () => {
  const { actCalls } = renderScreen(<PermissionPrompt kind="calendars" />, {
    slices: { permissions: perm('denied') },
  })
  fireEvent.click(screen.getByRole('button', { name: 'Open Settings' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.openSettings', params: { kind: 'calendars' } }]))
})

test('unknownFallsBackToRequest', async () => {
  const { actCalls } = renderScreen(<PermissionPrompt kind="calendars" />, {
    slices: { permissions: perm('unknown') },
  })
  fireEvent.click(screen.getByRole('button', { name: 'Grant access' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'permissions.request', params: { kind: 'calendars' } }]))
})
