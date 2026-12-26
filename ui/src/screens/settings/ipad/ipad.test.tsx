import { act as flush, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { ConfirmDialog } from '../../../components/ConfirmDialog'
import { Toast } from '../../../components/Toast'
import type { LanSlice, SettingsSlice } from '../../../contract'
import { releaseWakeLock } from '../../../lib/pwa/wakeLock'
import { useStore, useToast } from '../../../store/store'
import { fx, renderScreen } from '../../../test/harness'
import SettingsScreen from '..'
const openCategory = (name: string) => fireEvent.click(screen.getByRole('button', { name }))

afterEach(async () => {
  await releaseWakeLock()
  localStorage.removeItem('ledge.keepawake.video')
  localStorage.removeItem('ledge.keepawake')
  localStorage.removeItem('ledge.chime')
  Reflect.deleteProperty(navigator, 'audioSession')
  vi.restoreAllMocks()
})

const settings = () => (fx('settings').data as SettingsSlice)
const lanFixture = () => (fx('lan').data as LanSlice)
const now = 1_795_694_400

beforeEach(() => {
  vi.clearAllMocks()
  useToast.setState({ message: undefined })
})

function renderAccess(data = lanFixture(), config = settings()) {
  const view = renderScreen(<><SettingsScreen /><ConfirmDialog /><Toast /></>, {
    slices: { settings: { ...fx('settings'), data: config }, lan: { ...fx('lan'), data } },
  })
  openCategory('iPad access')
  return view
}

// A paired device's lan slice carries no port, and its Settings is one screen with no categories.
const renderPaired = (scope = 'control', settingsEnv = fx('settings')) => {
  const appinfo = fx('appinfo')
  return renderScreen(<><SettingsScreen /><Toast /></>, {
    slices: {
      settings: settingsEnv,
      appinfo: { ...appinfo, data: { ...(appinfo.data as object), client: { kind: 'lan', scope } } },
      lan: { ...fx('lan'), data: { enabled: true } },
    },
  })
}

test('each listener URL can be copied', async () => {
  const clipboard = { writeText: vi.fn().mockResolvedValue(undefined) }
  const previous = Object.getOwnPropertyDescriptor(navigator, 'clipboard')
  Object.defineProperty(navigator, 'clipboard', { configurable: true, value: clipboard })
  try {
    renderAccess()
    fireEvent.click(screen.getAllByRole('button', { name: 'Copy' })[0]!)
    await waitFor(() => expect(screen.getByText('Copied')).toBeTruthy())
    expect(clipboard.writeText).toHaveBeenCalledWith(lanFixture().urls?.[0])
  } finally {
    if (previous) Object.defineProperty(navigator, 'clipboard', previous)
    else Reflect.deleteProperty(navigator, 'clipboard')
  }
})

test('starts pairing with the selected scope', async () => {
  const { actCalls } = renderAccess({ ...lanFixture(), pairing: undefined })
  fireEvent.click(screen.getByRole('radio', { name: 'View only' }))
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Pair a device' })))
  expect(actCalls).toContainEqual({ name: 'lan.pairing.start', params: { scope: 'view' } })
})

test('shows the grouped code, loopback QR and countdown until expiry', async () => {
  vi.useFakeTimers()
  vi.setSystemTime(now * 1000)
  const pairing = { ...lanFixture().pairing!, code: '123456', expiresAt: now + 300, qrAssetId: 'qr-1' }
  const { actCalls } = renderAccess({ ...lanFixture(), pairing })
  expect(screen.getByText('123 456')).toBeTruthy()
  expect(screen.getByRole('img', { name: 'Pairing QR code' }).getAttribute('src')).toBe('/api/assets/qr/qr-1')
  expect(screen.getByText('05:00')).toBeTruthy()
  flush(() => vi.advanceTimersByTime(61_000))
  expect(screen.getByText('03:59')).toBeTruthy()
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Cancel' })))
  expect(actCalls).toContainEqual({ name: 'lan.pairing.cancel', params: {} })
  flush(() => vi.advanceTimersByTime(239_000))
  expect(screen.getByText('Code expired')).toBeTruthy()
  expect(screen.queryByRole('img', { name: 'Pairing QR code' })).toBeNull()
})

test('shows devices and announces a newly paired device', () => {
  const lan = lanFixture()
  renderAccess(lan)
  const rows = screen.getAllByRole('listitem')
  expect(within(rows[0]!).getByText('iPad Pro')).toBeTruthy()
  expect(within(rows[0]!).getByText('Control')).toBeTruthy()
  expect(within(rows[0]!).getByText(/^Last seen \d\d:\d\d$/)).toBeTruthy()
  expect(within(rows[1]!).getByText('View')).toBeTruthy()
  expect(within(rows[1]!).getByText('—')).toBeTruthy()
  const device = { id: 'new', name: 'Office iPad', scope: 'view' as const, pairedAt: now }
  flush(() => useStore.setState((s) => ({
    slices: { ...s.slices, lan: { ...fx('lan'), data: { ...lan, devices: [...lan.devices!, device] } } },
  })))
  expect(screen.getByText('Paired Office iPad')).toBeTruthy()
})

test('renames a device and confirms before revoking', async () => {
  const { actCalls } = renderAccess()
  const row = within(screen.getAllByRole('listitem')[0]!)
  fireEvent.click(row.getByRole('button', { name: 'Rename' }))
  fireEvent.change(row.getByRole('textbox', { name: 'New device name' }), { target: { value: 'Desk iPad' } })
  await flush(async () => fireEvent.click(row.getByRole('button', { name: 'Save name' })))
  expect(actCalls).toContainEqual({ name: 'lan.device.rename', params: { id: 'dev-3f9a2c', name: 'Desk iPad' } })
  fireEvent.click(row.getByRole('button', { name: 'Revoke' }))
  expect(screen.getByText('Revoke iPad Pro?')).toBeTruthy()
  let confirm = within(document.querySelector('[data-confirm]') as HTMLElement)
  await flush(async () => fireEvent.click(confirm.getByText('Cancel')))
  expect(actCalls).toHaveLength(1)
  fireEvent.click(row.getByRole('button', { name: 'Revoke' }))
  confirm = within(document.querySelector('[data-confirm]') as HTMLElement)
  await flush(async () => fireEvent.click(confirm.getByText('Revoke')))
  expect(actCalls).toContainEqual({ name: 'lan.device.revoke', params: { id: 'dev-3f9a2c' } })
})

test.each([
  [true, false, true],
  [true, true, false],
  [false, false, false],
])('shows plaintext warning with enabled=%s, tls=%s', (enabled, tls, warns) => {
  renderAccess({ ...lanFixture(), enabled, tls })
  const warning = screen.queryByTestId('lan-tls-warning')
  expect(Boolean(warning)).toBe(warns)
  if (warns) expect(warning?.textContent).toBe('Traffic on this network is not encrypted — use a trusted network or enable HTTPS')
})

test('saves HTTPS fields only when both paths are present or both absent', async () => {
  const { actCalls } = renderAccess()
  const cert = screen.getByRole('textbox', { name: 'Certificate path' })
  const key = screen.getByRole('textbox', { name: 'Key path' })
  const hostnames = screen.getByRole('textbox', { name: 'Additional hostnames' })
  const save = screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement
  fireEvent.change(cert, { target: { value: '' } })
  fireEvent.change(key, { target: { value: '' } })
  expect(save.disabled).toBe(false)
  fireEvent.change(cert, { target: { value: '/cert.pem' } })
  expect(save.disabled).toBe(true)
  fireEvent.change(key, { target: { value: '/key.pem' } })
  fireEvent.change(hostnames, { target: { value: 'mac.local, , example.test' } })
  expect(save.disabled).toBe(false)
  await flush(async () => fireEvent.click(save))
  expect(actCalls).toContainEqual({
    name: 'settings.set',
    params: { ...settings(), lan: {
      ...settings().lan,
      hostnames: ['mac.local', 'example.test'],
      tls: { certPath: '/cert.pem', keyPath: '/key.pem' },
    } },
  })
})

test('clearing Additional hostnames returns to clean state when hostnames started empty', () => {
  const base = settings()
  const config = { ...base, lan: { ...base.lan!, hostnames: [] } }
  renderAccess(lanFixture(), config)
  const hostnames = screen.getByRole('textbox', { name: 'Additional hostnames' })
  const save = screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement
  expect(save.disabled).toBe(true)
  fireEvent.change(hostnames, { target: { value: 'mac.local' } })
  expect(save.disabled).toBe(false)
  fireEvent.change(hostnames, { target: { value: '' } })
  expect(save.disabled).toBe(true)
})

test('shows a listener failure and leaves its configuration available', () => {
  const lan = { ...fx('lan', 'unavailable'), message: 'TLS certificate unreadable' }
  renderScreen(<SettingsScreen />, { slices: { settings: fx('settings'), lan } })
  openCategory('iPad access')
  expect(screen.getByText('TLS certificate unreadable')).toBeTruthy()
  expect(screen.getByRole('textbox', { name: 'Certificate path' })).toBeTruthy()
})

test('HTTP shows an honest disabled switch and iPad guidance without using media', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  localStorage.setItem('ledge.keepawake.video', 'true')
  const { actCalls } = renderPaired()
  expect(screen.queryByRole('switch', { name: 'iPad access' })).toBeNull()
  expect(screen.queryByRole('button', { name: 'Pair a device' })).toBeNull()
  expect(screen.queryByText('Paired devices')).toBeNull()
  expect(screen.getByText('Change other settings on the Mac.')).toBeTruthy()
  const toggle = screen.getByRole('switch', { name: 'Keep screen on' }) as HTMLInputElement
  expect(toggle.disabled).toBe(true)
  expect(toggle.checked).toBe(false)
  expect(screen.getByText(/HTTPS/)).toBeTruthy()
  expect(screen.getByText(/Auto-Lock/)).toBeTruthy()
  await flush(async () => fireEvent.click(document.body))
  expect(play).not.toHaveBeenCalled()
  expect(actCalls).toEqual([])
})

test('retry after native denial uses only the screen lock API', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  const request = vi.fn().mockRejectedValueOnce(new Error('denied'))
    .mockResolvedValue(Object.assign(new EventTarget(), { released: false, release: vi.fn(async () => {}) }))
  vi.stubGlobal('navigator', { wakeLock: { request } })
  renderPaired()
  await flush(async () => fireEvent.click(screen.getByRole('switch', { name: 'Keep screen on' })))
  expect(screen.getByText(/screen may lock/i)).toBeTruthy()
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Try again' })))
  expect(screen.getByText('Screen Wake Lock active')).toBeTruthy()
  expect(request).toHaveBeenCalledTimes(2)
  expect(play).not.toHaveBeenCalled()
  await flush(async () => fireEvent.click(screen.getByRole('switch', { name: 'Keep screen on' })))
  expect(localStorage.getItem('ledge.keepawake')).toBe('false')
})

test.each(['view', 'control'])('a %s iPad sees only its own switches, none of the Mac settings', async (scope) => {
  const sentinel = Object.assign(new EventTarget(), { released: false, release: vi.fn(async () => {}) })
  vi.stubGlobal('navigator', { wakeLock: { request: async () => sentinel } })
  const { actCalls } = renderPaired(scope)
  expect(screen.queryByRole('navigation', { name: 'Settings categories' })).toBeNull()
  expect(screen.queryByRole('button', { name: 'Save' })).toBeNull()
  expect(screen.queryByRole('button', { name: 'Discard' })).toBeNull()
  expect(screen.queryAllByRole('checkbox')).toEqual([])
  expect(screen.getAllByRole('switch')).toHaveLength(2)
  expect(screen.getByText('Change other settings on the Mac.')).toBeTruthy()
  const toggle = screen.getByRole('switch', { name: 'Keep screen on' })
  await flush(async () => fireEvent.click(toggle))
  expect(screen.getByText('Screen Wake Lock active')).toBeTruthy()
  expect(actCalls).toEqual([])
})

test('the iPad switches still work when the Mac settings cannot be read', () => {
  renderPaired('control', { rev: 1, status: 'denied', message: 'Settings unavailable', updatedAt: 1 })
  expect(screen.getByRole('switch', { name: 'Chime' })).toBeTruthy()
  expect(screen.queryByText('Settings unavailable')).toBeNull()
})

test('discarding from another category clears HTTPS edits', () => {
  renderScreen(<SettingsScreen />, { slices: { settings: fx('settings'), lan: fx('lan') } })
  openCategory('iPad access')
  fireEvent.change(screen.getByRole('textbox', { name: 'Additional hostnames' }), { target: { value: 'draft.local' } })
  openCategory('Approval')
  expect(screen.getByRole('status').textContent).toContain('Unsaved changes')
  fireEvent.click(screen.getByRole('button', { name: 'Discard' }))
  openCategory('iPad access')
  expect((screen.getByRole('textbox', { name: 'Additional hostnames' }) as HTMLInputElement).value)
    .toBe(settings().lan?.hostnames.join(', '))
})

test('saving a dirty Settings form preserves display and HTTPS changes received meanwhile', async () => {
  const initial = settings()
  const { actCalls } = renderScreen(<SettingsScreen />, {
    slices: { settings: fx('settings'), lan: fx('lan') },
  })
  openCategory('Approval')
  fireEvent.change(screen.getByLabelText('Approval timeout (seconds)'), { target: { value: '60' } })
  const live = {
    ...initial,
    ui: { mode: 'network' },
    lan: { ...initial.lan, hostnames: ['new.local'] },
  }
  flush(() => useStore.setState((state) => ({
    slices: { ...state.slices, settings: { ...fx('settings'), data: live } },
  })))
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Save' })))
  expect(actCalls).toContainEqual({
    name: 'settings.set',
    params: { ...live, approvalTimeoutSec: 60 },
  })
})

test('a paired iPad chimes unless it is switched off', () => {
  Object.defineProperty(navigator, 'audioSession', { configurable: true, value: { type: 'auto' } })
  vi.stubGlobal('AudioContext', class {})
  renderPaired()
  const toggle = screen.getByRole('switch', { name: 'Chime' }) as HTMLInputElement
  expect(toggle.disabled).toBe(false)
  expect(toggle.checked).toBe(true)
  expect(screen.getByText('Tap anywhere to turn on sound')).toBeTruthy()
  fireEvent.click(toggle)
  expect(localStorage.getItem('ledge.chime')).toBe('off')
  expect(toggle.checked).toBe(false)
  expect(screen.queryByText('Tap anywhere to turn on sound')).toBeNull()
})

test('the chime is unavailable where it would interrupt other audio', () => {
  renderPaired()
  const toggle = screen.getByRole('switch', { name: 'Chime' }) as HTMLInputElement
  expect(toggle.disabled).toBe(true)
  expect(toggle.checked).toBe(false)
  expect(screen.getByText('This browser can’t play a chime without interrupting other audio.')).toBeTruthy()
})
