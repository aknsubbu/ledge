import { act as rtlAct, fireEvent, screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { SettingsSlice } from '../contract'
import { useStore } from '../store/store'
import { fx, renderScreen } from '../test/harness'
import { HostView } from './HostApp'
import { hostStatus } from './statusText'

const flush = (fn: () => void) => rtlAct(async () => fn())

test.each([
  ['window', undefined, 'iPad access is off'],
  ['network', { control: 0, view: 0 }, 'No iPad connected · approvals go to the terminal'],
  ['network', { control: 0, view: 1 }, 'iPad connected, view only · approvals go to the terminal'],
  ['both', { control: 1, view: 0 }, 'iPad connected'],
  ['both', { control: 1, view: 1 }, '2 devices connected'],
] as const)('status for %s', (mode, devices, text) => {
  expect(hostStatus(mode, devices).text).toBe(text)
})

const mount = (mode: 'window' | 'network' | 'both') => renderScreen(<HostView />, { slices: {
  settings: { ...fx('settings'), data: { ...(fx('settings').data as SettingsSlice), ui: { mode } } },
  lan: fx('lan'), permissions: fx('permissions'), appinfo: fx('appinfo'),
} })
const sent = (calls: { name: string; params: unknown }[]) => calls.find((c) => c.name === 'settings.set')?.params
const access = () => screen.getByRole('switch', { name: 'iPad access' }) as HTMLInputElement

test('shows settings without the dashboard', () => {
  mount('network')
  expect(document.querySelector('[data-screen="settings"]')).toBeTruthy()
  expect(document.getElementById('pad')).toBeNull()
  expect(document.getElementById('mini')).toBeNull()
})

test('the switch is on for both, and turning it on from window writes network', async () => {
  const first = mount('both')
  expect(access().checked).toBe(true)
  first.unmount()
  const { actCalls } = mount('window')
  expect(access().checked).toBe(false)
  await flush(() => fireEvent.click(access()))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'network' } })
})

test('asks before turning access off while devices are paired', async () => {
  const { actCalls } = mount('both')
  fireEvent.click(access())
  expect(screen.getByText('iPad clients will be disconnected')).toBeTruthy()
  await flush(() => fireEvent.click(screen.getByText('Cancel')))
  expect(actCalls).toEqual([])
  fireEvent.click(access())
  await flush(() => fireEvent.click(screen.getByText('Turn off')))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'window' } })
})

test('the Mac can jump to iPad access, again after moving elsewhere', async () => {
  mount('network')
  for (let i = 0; i < 2; i++) {
    await flush(() => { expect(window.ledgeShowSection?.('ipad')).toBe(true) })
    expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Permissions' }))
  }
})

test('a page asked for while the settings are still loading opens once they arrive', async () => {
  renderScreen(<HostView />, { slices: { lan: fx('lan'), permissions: fx('permissions'), appinfo: fx('appinfo') } })
  await flush(() => { window.ledgeShowSection?.('ipad') })
  await flush(() => useStore.setState((state) => ({ slices: { ...state.slices, settings: fx('settings') } })))
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
})

test('Pair iPad turns access on and opens iPad access', async () => {
  const { actCalls } = mount('window')
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Pair iPad' })))
  expect(sent(actCalls)).toMatchObject({ ui: { mode: 'network' } })
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
})
