import { act as rtlAct, fireEvent, screen, within } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import type { LanSlice, SettingsSlice } from '../contract'
import { useStore, useToast } from '../store/store'
import { fx, renderScreen } from '../test/harness'
import { HostView } from './HostApp'
import { hostStatus } from './statusText'

const flush = (fn: () => void) => rtlAct(async () => fn())

afterEach(() => useToast.setState({ message: undefined }))

test.each([
  ['window', undefined, 'iPad off', 'iPad access is off'],
  ['network', { control: 0, view: 0 }, 'No iPad', 'No iPad connected · approvals go to the terminal'],
  ['network', { control: 0, view: 1 }, 'View only', 'iPad connected, view only · approvals go to the terminal'],
  ['both', { control: 1, view: 0 }, 'iPad on', 'iPad connected'],
  ['both', { control: 1, view: 1 }, '2 devices', '2 devices connected'],
] as const)('status for %s', (mode, devices, short, text) => {
  expect(hostStatus(mode, devices)).toMatchObject({ short, text })
})

const mount = (mode: 'window' | 'network' | 'both') => renderScreen(<HostView />, { slices: {
  settings: { ...fx('settings'), data: { ...(fx('settings').data as SettingsSlice), ui: { mode } } },
  lan: fx('lan'), permissions: fx('permissions'), appinfo: fx('appinfo'),
} })
const sent = (calls: { name: string; params: unknown }[]) => calls.find((c) => c.name === 'settings.set')?.params
const access = () => screen.getByRole('switch', { name: 'iPad access' }) as HTMLInputElement
const tab = (name: string) => screen.getByRole('button', { name })
const headings = () => screen.queryAllByRole('heading', { level: 3 }).map((h) => h.textContent)

test('opens on iPad with four groups and no Save bar', () => {
  mount('network')
  const nav = screen.getByRole('navigation', { name: 'Settings' })
  const buttons = within(nav).getAllByRole('button')
  expect(buttons).toHaveLength(4)
  ;['iPad', 'Mac', 'Agents', 'Dashboard'].forEach((name, i) =>
    expect(within(nav).getByRole('button', { name })).toBe(buttons[i]))
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
  expect(screen.queryByRole('button', { name: /Save|Discard/ })).toBeNull()
  expect(document.getElementById('pad')).toBeNull()
  expect(document.getElementById('mini')).toBeNull()
})

test("lists each group's settings in order", () => {
  mount('network')
  fireEvent.click(tab('Mac'))
  expect(headings().slice(0, 2)).toEqual(['General', 'Permissions'])
  expect(tab('Mac').getAttribute('aria-description')).toBe('1 blocked')
  fireEvent.click(tab('Dashboard'))
  expect(headings()).toEqual(['City and units', 'Countdown', 'Window map', 'Focus shortcuts', 'Dock apps',
    'Scan roots', 'Pinned servers'])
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
  const dialog = () => within(document.querySelector('[data-confirm]') as HTMLElement)
  await flush(() => fireEvent.click(dialog().getByText('Cancel')))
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
    fireEvent.click(tab('Mac'))
  }
})

test('a page asked for while the settings are still loading opens once they arrive', async () => {
  renderScreen(<HostView />, { slices: { lan: fx('lan'), permissions: fx('permissions'), appinfo: fx('appinfo') } })
  await flush(() => { window.ledgeShowSection?.('ipad') })
  await flush(() => useStore.setState((state) => ({ slices: { ...state.slices, settings: fx('settings') } })))
  expect(document.querySelector('[data-section="ipad"]')).toBeTruthy()
})

test.each([
  ['leaving the field', (input: HTMLInputElement) => input.blur()],
  ['Return', (input: HTMLInputElement) => fireEvent.keyDown(input, { key: 'Enter' })],
  ['changing group', () => fireEvent.click(tab('Mac'))],
])('saves a typed value on %s, not while typing', async (_, commit) => {
  const { actCalls } = mount('network')
  fireEvent.click(tab('Dashboard'))
  const input = screen.getByLabelText('Countdown label') as HTMLInputElement
  input.focus()
  await flush(() => fireEvent.change(input, { target: { value: 'Demo' } }))
  expect(actCalls).toEqual([])
  await flush(() => { commit(input) })
  expect(sent(actCalls)).toMatchObject({ countdown: { label: 'Demo' } })
  expect(useToast.getState().message).toBeUndefined()
})

test('shows the unencrypted warning outside the folded HTTPS section', () => {
  mount('network')
  const warning = screen.getByTestId('lan-tls-warning')
  expect(warning.closest('details')).toBeNull()
  expect(screen.getByText('Your own certificate', { selector: 'summary' }).closest('details')!.open).toBe(false)
})

const rows = () => [...document.querySelectorAll<HTMLDetailsElement>('[data-section="pinnedServers"] details')]
const summaries = () => rows().map((r) => r.querySelector('summary')!.textContent)
const addServer = () => flush(() => fireEvent.click(screen.getByRole('button', { name: 'Add server' })))

test('shows servers as one line each and opens a new one', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  expect(summaries()).toEqual(['Vite dev', 'API'])
  expect(rows().some((r) => r.open)).toBe(false)
  await addServer()
  expect(rows()[2]!.open).toBe(true)
})

test('removing a server leaves the others open or shut as they were', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  rows()[1]!.open = true
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Remove Pinned server 1' })))
  expect(summaries()).toEqual(['API'])
  expect(rows()[0]!.open).toBe(true)
})

test('gives a new server a key no other has', async () => {
  mount('network')
  fireEvent.click(tab('Dashboard'))
  await addServer()
  await new Promise((r) => setTimeout(r, 2))
  await addServer()
  await flush(() => fireEvent.click(screen.getByRole('button', { name: 'Remove Pinned server 3' })))
  await addServer()
  const keys = screen.getAllByLabelText(/^Pinned server \d key$/).map((i) => (i as HTMLInputElement).value)
  expect(new Set(keys).size).toBe(keys.length)
})

test('shows templates as one line each', () => {
  mount('network')
  fireEvent.click(tab('Agents'))
  const lines = [...document.querySelectorAll('[data-section="templates"] summary')].map((s) => s.textContent)
  expect(lines).toEqual(['Run tests', 'Review diff'])
})

test('keeps the HTTPS fields in reach when the listener has failed', () => {
  renderScreen(<HostView />, { slices: {
    settings: fx('settings'), lan: fx('lan', 'unavailable'), permissions: fx('permissions'), appinfo: fx('appinfo'),
  } })
  expect(screen.getByLabelText('Certificate path')).toBeTruthy()
  expect(screen.getByText('Your own certificate', { selector: 'summary' }).closest('details')!.open).toBe(true)
})

test('sends a replaced certificate and key together', async () => {
  const { actCalls } = mount('network')
  const cert = screen.getByLabelText('Certificate path') as HTMLInputElement
  const key = screen.getByLabelText('Key path') as HTMLInputElement
  cert.focus()
  await flush(() => fireEvent.change(cert, { target: { value: '/new.crt' } }))
  await flush(() => key.focus())
  expect(actCalls).toEqual([])
  await flush(() => fireEvent.change(key, { target: { value: '/new.key' } }))
  await flush(() => key.blur())
  expect(actCalls).toHaveLength(1)
  expect(sent(actCalls)).toMatchObject({ lan: { tls: { certPath: '/new.crt', keyPath: '/new.key' } } })
})

test('says why a cleared dock app has not been saved, and keeps it', async () => {
  const { actCalls } = mount('network')
  fireEvent.click(tab('Dashboard'))
  const app = screen.getByRole('textbox', { name: 'Dock app 1' }) as HTMLInputElement
  app.focus()
  await flush(() => fireEvent.change(app, { target: { value: '' } }))
  await flush(() => app.blur())
  expect(screen.getByText('Needed before this can be saved.')).toBeTruthy()
  expect(actCalls).toEqual([])
})

test('holds half an HTTPS pair while another app is in front', async () => {
  const { actCalls } = mount('network')
  const cert = screen.getByLabelText('Certificate path') as HTMLInputElement
  const key = screen.getByLabelText('Key path') as HTMLInputElement
  cert.focus()
  await flush(() => fireEvent.change(cert, { target: { value: '/new.crt' } }))
  // Switching apps leaves the field focused and only tells it that focus is gone.
  await flush(() => fireEvent.focusOut(cert))
  expect(actCalls).toEqual([])
  await flush(() => key.focus())
  await flush(() => fireEvent.change(key, { target: { value: '/new.key' } }))
  await flush(() => key.blur())
  expect(actCalls).toHaveLength(1)
  expect(sent(actCalls)).toMatchObject({ lan: { tls: { certPath: '/new.crt', keyPath: '/new.key' } } })
})

// The settings fixture has its own certificate paths; Ledge's certificate is offered only without them.
function mountHttps(lan: Partial<LanSlice> = {}, ownPaths = false, respond?: Parameters<typeof renderScreen>[1] extends infer O ? O extends { respond?: infer R } ? R : never : never) {
  const settings = fx('settings').data as SettingsSlice
  return renderScreen(<HostView />, { slices: {
    settings: { ...fx('settings'), data: { ...settings, lan: { ...settings.lan!, tls: ownPaths ? settings.lan!.tls : undefined } } },
    lan: { ...fx('lan'), data: { ...(fx('lan').data as LanSlice), ...lan } },
    permissions: fx('permissions'), appinfo: fx('appinfo'),
  }, respond })
}
const httpsOn: Partial<LanSlice> = {
  tls: true, certificate: { name: 'Ledge-Mac.local', expiresAt: 1900000000 }, urls: ['https://Ledge-Mac.local:47822'],
}
const click = (name: string) => flush(() => fireEvent.click(screen.getByRole('button', { name })))
const answer = (label: string) =>
  flush(() => fireEvent.click(within(document.querySelector('[data-confirm]') as HTMLElement).getByText(label)))

test('turning HTTPS on asks first, because paired iPads are signed out', async () => {
  const { actCalls } = mountHttps()
  await click('Turn on HTTPS')
  await answer('Cancel')
  expect(actCalls).toEqual([])
  await click('Turn on HTTPS')
  await answer('Turn on')
  expect(actCalls).toEqual([{ name: 'lan.https.enable', params: {} }, { name: 'lan.https.share', params: {} }])
})

test('one press makes the certificate and opens AirDrop', async () => {
  const { actCalls } = mountHttps({ devices: [] })
  await click('Turn on HTTPS')
  expect(actCalls).toEqual([{ name: 'lan.https.enable', params: {} }, { name: 'lan.https.share', params: {} }])
})

test('AirDrop stays shut when HTTPS could not be turned on', async () => {
  const { actCalls } = mountHttps({ devices: [] }, false, () => ({ ok: false, error: { code: 'internal', message: 'no' } }))
  await click('Turn on HTTPS')
  expect(actCalls).toEqual([{ name: 'lan.https.enable', params: {} }])
})

test('with HTTPS on, the certificate can be sent to the iPad and HTTPS turned off', async () => {
  const { actCalls } = mountHttps({ ...httpsOn, devices: [] })
  expect(screen.getByText(/certificate for Ledge-Mac\.local, until/)).toBeTruthy()
  expect(screen.queryByRole('button', { name: 'Turn on HTTPS' })).toBeNull()
  expect(screen.queryByText(/off and on again/)).toBeNull()
  await click('Open AirDrop again')
  await click('Turn off HTTPS')
  expect(actCalls).toEqual([{ name: 'lan.https.share', params: {} }, { name: 'lan.https.disable', params: {} }])
})

test('says to make a new certificate when the Mac was renamed or it expired', () => {
  mountHttps({ ...httpsOn, urls: ['https://new-name.local:47822'] })
  expect(screen.getByText(/renamed.*off and on again/)).toBeTruthy()
})

test('says when the certificate has expired', () => {
  mountHttps({ ...httpsOn, certificate: { name: 'Ledge-Mac.local', expiresAt: 1000 } })
  expect(screen.getByText(/expired.*off and on again/)).toBeTruthy()
})

test('offers HTTPS only while iPad access is on, but can still turn it off', () => {
  mountHttps({ enabled: false })
  expect(screen.queryByRole('button', { name: 'Turn on HTTPS' })).toBeNull()
})

test('keeps Turn off within reach while iPad access is off', () => {
  mountHttps({ ...httpsOn, enabled: false, urls: [] })
  expect(screen.getByRole('button', { name: 'Turn off HTTPS' })).toBeTruthy()
  expect(screen.queryByText(/renamed/)).toBeNull()
})

test("offers no certificate of Ledge's while your own is set", () => {
  mountHttps({}, true)
  expect(screen.queryByRole('button', { name: 'Turn on HTTPS' })).toBeNull()
})
