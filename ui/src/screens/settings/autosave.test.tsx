import { act as rtlAct } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import type { SettingsSlice } from '../../contract'
import { useStore, useToast } from '../../store/store'
import type { ActionResult } from '../../store/types'
import { fx, renderScreen, type HarnessOptions } from '../../test/harness'
import { useAutoSaveDraft } from './autosave'
import type { SettingsDraft } from './draft'

afterEach(() => {
  useToast.setState({ message: undefined })
  document.querySelectorAll('body > input').forEach((input) => input.remove())
})

const settings = () => fx('settings').data as SettingsSlice

function probe(respond?: HarnessOptions['respond'], data = settings()) {
  let d!: SettingsDraft
  function Probe() { d = useAutoSaveDraft(); return null }
  const { actCalls } = renderScreen(<Probe />, { slices: { settings: { ...fx('settings'), data } }, respond })
  return {
    get d() { return d },
    set: (path: string, value: unknown) => rtlAct(async () => d.set(path, value)),
    save: () => rtlAct(async () => { await d.save() }),
    sent: () => actCalls.filter((c) => c.name === 'settings.set').map((c) => c.params as SettingsSlice),
  }
}

// A focused text field, as while someone is typing.
function typing() {
  const input = document.body.appendChild(document.createElement('input'))
  input.focus()
  return input
}

test('saves each change as it is made', async () => {
  const p = probe()
  await p.set('/notifications', false)
  await p.save()
  expect(p.sent().map((s) => s.notifications)).toEqual([false])
})

test('queues a change made while a save is in flight', async () => {
  let release!: () => void
  const held = new Promise<ActionResult>((resolve) => { release = () => resolve({ ok: true }) })
  let calls = 0
  const p = probe(() => (++calls === 1 ? held : { ok: true }))
  await p.set('/launchAtLogin', false)
  await p.set('/notifications', false)
  expect(p.sent()).toHaveLength(1)
  await rtlAct(async () => release())
  await p.save()
  expect(p.sent()).toHaveLength(2)
  expect(p.sent()[1]).toMatchObject({ launchAtLogin: false, notifications: false })
})

test('holds back an invalid value and nothing else', async () => {
  const p = probe()
  await p.set('/approvalTimeoutSec', 5)
  expect(p.sent()).toEqual([])
  await p.set('/notifications', false)
  expect(p.sent()[0]).toMatchObject({ approvalTimeoutSec: 50, notifications: false })
  expect(p.d.draft.approvalTimeoutSec).toBe(5)
  expect(p.d.errors.map((e) => e.path)).toContain('/approvalTimeoutSec')
})

test('keeps a failed change and sends it again', async () => {
  let calls = 0
  const p = probe(() => (++calls === 1 ? { ok: false, error: { code: 'internal', message: 'disk full' } } : { ok: true }))
  await p.set('/units', 'F')
  expect(p.d.draft.units).toBe('F')
  expect(useToast.getState().message).toBe('disk full')
  await p.save()
  expect(p.sent().map((s) => s.units)).toEqual(['F', 'F'])
})

test('sends a new row once it is filled', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  expect(p.sent()).toEqual([])
  await p.set('/dock/3', 'com.apple.Safari')
  expect(p.sent()[0]!.dock).toHaveLength(4)
})

test('adds and removes a blank row without sending', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  await p.set('/dock/3', undefined)
  expect(p.sent()).toEqual([])
})

test('saves a removal while a new row is still blank', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  await p.set('/dock/0', undefined)
  expect(p.sent()[0]!.dock).toEqual(['com.brave.Browser', 'com.apple.dt.Xcode'])
  expect(p.d.draft.dock).toHaveLength(3)
})

test('holds a half-filled row', async () => {
  const p = probe()
  await p.set('/promptTemplates/2', { id: 't', label: '', text: '' })
  await p.set('/promptTemplates/2/label', 'Ship')
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.path)).toContain('/promptTemplates/2/text')
  await p.set('/notifications', false)
  expect(p.sent()[0]!.promptTemplates).toHaveLength(2)
})

test('refuses two servers with one key', async () => {
  const p = probe()
  await p.set('/pinnedServers/1/key', 'ledge-ui')
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.message)).toContain('Another server already uses this key.')
})

test('holds a saved server whose label is cleared, and does not drop it', async () => {
  const p = probe()
  await p.set('/pinnedServers/1/label', '')
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.path)).toContain('/pinnedServers/1/label')
})

test('waits for both HTTPS paths', async () => {
  const data = settings()
  delete data.lan!.tls
  const p = probe(undefined, data)
  await p.set('/lan/tls', { certPath: '/c', keyPath: '' })
  expect(p.sent()).toEqual([])
  await p.set('/lan/tls', { certPath: '/c', keyPath: '/k' })
  expect(p.sent()[0]!.lan!.tls).toEqual({ certPath: '/c', keyPath: '/k' })
})

test('waits while a field is being typed in', async () => {
  const p = probe()
  typing()
  await p.set('/countdown/label', 'Demo')
  expect(p.sent()).toEqual([])
  await p.save()
  expect(p.sent()[0]!.countdown!.label).toBe('Demo')
})

test('keeps both when a switch is flipped straight after typing', async () => {
  const p = probe()
  const input = typing()
  await p.set('/countdown/label', 'Demo')
  input.blur()
  await p.set('/notifications', false)
  await p.save()
  expect(p.sent().at(-1)).toMatchObject({ notifications: false, countdown: { label: 'Demo' } })
})

test('holds a cleared entry instead of removing it, and saves the rest of its list', async () => {
  const p = probe()
  await p.set('/dock/0', '')
  await p.set('/scanRoots/0', '')
  expect(p.sent()).toEqual([])
  expect(p.d.errors.map((e) => e.path)).toEqual(expect.arrayContaining(['/dock/0', '/scanRoots/0']))
  await p.set('/dock/1', undefined)
  expect(p.sent()[0]!.dock).toEqual(['com.apple.Terminal', 'com.apple.dt.Xcode'])
  expect(p.sent()[0]!.scanRoots).toEqual(['~/Dev'])
})

test('never removes a server that was only emptied', async () => {
  const p = probe()
  await p.set('/pinnedServers/1/label', '')
  await p.set('/pinnedServers/1/key', 'other')
  await p.set('/notifications', false)
  expect(p.sent()[0]!.pinnedServers.map((s) => s.key)).toEqual(['ledge-ui', 'api'])
})

test('saves a removal while another row is half filled', async () => {
  const p = probe()
  await p.set('/promptTemplates/2', { id: 't', label: '', text: '' })
  await p.set('/promptTemplates/2/label', 'Ship')
  await p.set('/promptTemplates/0', undefined)
  expect(p.sent()[0]!.promptTemplates.map((t) => t.id)).toEqual(['review'])
  expect(p.d.draft.promptTemplates.map((t) => t.label)).toEqual(['Review diff', 'Ship'])
})

test('says nothing about a new row until it is typed in', async () => {
  const p = probe()
  await p.set('/pinnedServers/2', { key: 'server-x', label: '', port: 3000 })
  expect(p.d.errors).toEqual([])
  await p.set('/pinnedServers/2/port', 8081)
  expect(p.d.errors.map((e) => e.path)).toEqual(['/pinnedServers/2/label'])
})

// The Mac's update for the settings, as its stream would deliver it.
const arrive = (data: SettingsSlice) => rtlAct(async () =>
  useStore.setState((s) => ({ slices: { ...s.slices,
    settings: { ...s.slices.settings!, rev: s.slices.settings!.rev + 1, data } } })))

test('an older update landing during a later save does not undo it', async () => {
  let release!: () => void
  let calls = 0
  const p = probe(() => (++calls === 2
    ? new Promise<ActionResult>((resolve) => { release = () => resolve({ ok: true }) })
    : { ok: true }))
  await p.set('/launchAtLogin', false)
  await p.set('/notifications', false)
  await arrive({ ...settings(), launchAtLogin: false })
  await rtlAct(async () => release())
  expect(p.d.draft.notifications).toBe(false)
  await p.set('/units', 'F')
  await p.save()
  expect(p.sent().at(-1)).toMatchObject({ launchAtLogin: false, notifications: false, units: 'F' })
})

test('a change made from the menu bar is taken as current', async () => {
  const p = probe()
  await p.set('/notifications', false)
  await arrive({ ...settings(), notifications: false })
  await arrive({ ...settings(), notifications: false, ui: { mode: 'window' } })
  expect(p.d.draft.ui.mode).toBe('window')
  await p.set('/units', 'F')
  expect(p.sent().at(-1)).toMatchObject({ ui: { mode: 'window' }, units: 'F' })
})

test('holds a row that was added and saved, even while another new row waits', async () => {
  const p = probe()
  await p.set('/dock/3', '')
  await p.set('/dock/4', '')
  await p.set('/dock/3', 'com.apple.Safari')
  expect(p.sent()[0]!.dock).toHaveLength(4)
  await p.set('/dock/3', '')
  await p.set('/notifications', false)
  expect(p.sent().at(-1)!.dock).toContain('com.apple.Safari')
  expect(p.d.errors.map((e) => e.path)).toContain('/dock/3')
})
