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
  openCategory('Display & iPad access')
  return view
}

test('renders three modes and applies changes with the full live settings', async () => {
  const config = { ...settings(), ui: { mode: 'network' as const } }
  const { actCalls } = renderAccess(lanFixture(), config)
  expect(within(screen.getByRole('radiogroup', { name: 'Display mode' })).getAllByRole('radio')).toHaveLength(3)
  const labels = { window: 'Window', network: 'iPad', both: 'Both' }
  expect((screen.getByRole('radio', { name: labels[config.ui.mode] }) as HTMLInputElement).checked).toBe(true)
  fireEvent.click(screen.getByRole('radio', { name: 'Both' }))
  await waitFor(() => expect(actCalls).toContainEqual({
    name: 'settings.set',
    params: { ...settings(), ui: { ...settings().ui, mode: 'both' } },
  }))
})

test('asks before disconnecting devices by switching to Window', async () => {
  const { actCalls } = renderAccess()
  flush(() => useStore.setState((state) => ({
    slices: { ...state.slices, settings: { ...fx('settings'), data: { ...settings(), ui: { mode: 'both' } } } },
  })))
  fireEvent.click(screen.getByRole('radio', { name: 'Window' }))
  expect(screen.getByText('iPad clients will be disconnected')).toBeTruthy()
  await flush(async () => fireEvent.click(within(document.querySelector('[data-confirm]') as HTMLElement).getByText('Cancel')))
  expect(actCalls).toEqual([])
  fireEvent.click(screen.getByRole('radio', { name: 'Window' }))
  await flush(async () => fireEvent.click(screen.getByText('Switch to Window')))
  expect(actCalls).toContainEqual({ name: 'settings.set', params: { ...settings(), ui: { mode: 'window' } } })
})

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
  openCategory('Display & iPad access')
  expect(screen.getByText('TLS certificate unreadable')).toBeTruthy()
  expect(screen.getByRole('textbox', { name: 'Certificate path' })).toBeTruthy()
})

test('HTTP shows an honest disabled switch and iPad guidance without using media', async () => {
  const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue()
  localStorage.setItem('ledge.keepawake.video', 'true')
  const { actCalls } = renderAccess({ enabled: true })
  expect(screen.queryByRole('radiogroup', { name: 'Display mode' })).toBeNull()
  expect(screen.queryByRole('button', { name: 'Pair a device' })).toBeNull()
  expect(screen.queryByText('Paired devices')).toBeNull()
  expect(screen.getByText('Display mode, pairing and devices are managed on the Mac.')).toBeTruthy()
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
  renderAccess({ enabled: true })
  await flush(async () => fireEvent.click(screen.getByRole('switch', { name: 'Keep screen on' })))
  expect(screen.getByText(/screen may lock/i)).toBeTruthy()
  await flush(async () => fireEvent.click(screen.getByRole('button', { name: 'Try again' })))
  expect(screen.getByText('Screen Wake Lock active')).toBeTruthy()
  openCategory('City')
  openCategory('Display & iPad access')
  expect(screen.getByText('Screen Wake Lock active')).toBeTruthy()
  expect(request).toHaveBeenCalledTimes(2)
  expect(play).not.toHaveBeenCalled()
  await flush(async () => fireEvent.click(screen.getByRole('switch', { name: 'Keep screen on' })))
  expect(localStorage.getItem('ledge.keepawake')).toBe('false')
})

test('the real Settings screen leaves the iPad switch usable without enabling Mac fields', async () => {
  const sentinel = Object.assign(new EventTarget(), { released: false, release: vi.fn(async () => {}) })
  vi.stubGlobal('navigator', { wakeLock: { request: async () => sentinel } })
  const appinfo = fx('appinfo')
  const { actCalls } = renderScreen(<SettingsScreen />, {
    slices: {
      settings: fx('settings'),
      appinfo: { ...appinfo, data: { ...(appinfo.data as object), client: { kind: 'lan', scope: 'view' } } },
      lan: { ...fx('lan'), data: { enabled: true } },
    },
  })
  openCategory('Display & iPad access')
  const toggle = screen.getByRole('switch', { name: 'Keep screen on' })
  expect(toggle.matches(':disabled')).toBe(false)
  expect(screen.getByRole('button', { name: 'Save' }).matches(':disabled')).toBe(true)
  await flush(async () => fireEvent.click(toggle))
  expect(screen.getByText('Screen Wake Lock active')).toBeTruthy()
  openCategory('City')
  expect(screen.getByLabelText('Weather city').matches(':disabled')).toBe(true)
  expect(actCalls).toEqual([])
})

test('discarding from another category clears HTTPS edits', () => {
  renderScreen(<SettingsScreen />, { slices: { settings: fx('settings'), lan: fx('lan') } })
  openCategory('Display & iPad access')
  fireEvent.change(screen.getByRole('textbox', { name: 'Additional hostnames' }), { target: { value: 'draft.local' } })
  openCategory('Approval')
  expect(screen.getByRole('status').textContent).toContain('Unsaved changes')
  fireEvent.click(screen.getByRole('button', { name: 'Discard' }))
  openCategory('Display & iPad access')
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
