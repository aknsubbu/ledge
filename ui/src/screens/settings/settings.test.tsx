import { act as rtlAct, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { ConfirmDialog } from '../../components/ConfirmDialog'
import { useToast } from '../../store/store'
import type { SettingsSlice } from '../../contract'
import type { ActionResult, RawEnvelope, SliceName } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
import Screen from './index'

const flush = () => rtlAct(async () => {})
const settings = () => fx('settings').data as SettingsSlice
const plan = (alreadyInstalled = false) => ({
  settingsPath: '/tmp/settings.json',
  alreadyInstalled,
  diff: '--- settings.json\n+++ settings.json\n@@ -1,3 +1,4 @@\n+  "hooks": {}\n',
  changes: [],
  warnings: [],
})

function slices(over: Partial<Record<SliceName, RawEnvelope>> = {}): Partial<Record<SliceName, RawEnvelope>> {
  return { settings: fx('settings'), permissions: fx('permissions'), ...over }
}

function responder(installed = false) {
  return (name: string): ActionResult => {
    if (name === 'claude.install.preview') return { ok: true, data: plan(installed) }
    if (name === 'claude.install.apply') return { ok: true, data: { backupPath: '/tmp/backup.json' } }
    return { ok: true }
  }
}

const mount = (opts: Parameters<typeof renderScreen>[1]) =>
  renderScreen(
    <>
      <Screen />
      <ConfirmDialog />
    </>,
    opts,
  )
const names = (calls: { name: string }[]) => calls.map((c) => c.name)

afterEach(() => useToast.setState({ message: undefined }))

describe('Settings screen', () => {
  it('sectionsRenderFromFixture', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    for (const h of [
      'Claude Code',
      'Permissions',
      'Scan roots',
      'Pinned servers',
      'City',
      'Focus shortcuts',
      'Dock apps',
      'Display',
      'Approval',
      'Prompt templates',
    ]) {
      expect(screen.getByRole('heading', { name: h })).toBeTruthy()
    }
    expect((screen.getByLabelText('Weather city') as HTMLSelectElement).value).toBe('Amsterdam')
    expect((screen.getByLabelText('Pinned server 1 label') as HTMLInputElement).value).toBe('Vite dev')
    expect((screen.getByLabelText('Approval timeout (seconds)') as HTMLInputElement).value).toBe('50')
    expect((screen.getByLabelText('Template 2 label') as HTMLInputElement).value).toBe('Review diff')
  })

  it('invalidFieldShowsInlineAlertAndDisablesSave', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    const save = screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement
    expect(save.disabled).toBe(true) // clean
    fireEvent.change(screen.getByLabelText('Approval timeout (seconds)'), { target: { value: '9' } })
    expect(screen.getAllByRole('alert').length).toBeGreaterThan(0)
    expect(save.disabled).toBe(true)
    fireEvent.change(screen.getByLabelText('Approval timeout (seconds)'), { target: { value: '60' } })
    expect(screen.queryAllByRole('alert')).toHaveLength(0)
    expect(save.disabled).toBe(false)
  })

  it('saveSendsFullMergedValue', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    fireEvent.change(screen.getByLabelText('Approval timeout (seconds)'), { target: { value: '60' } })
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    await flush()
    const saves = actCalls.filter((c) => c.name === 'settings.set')
    expect(saves).toHaveLength(1)
    expect(saves[0]!.params).toEqual({ ...settings(), approvalTimeoutSec: 60 })
  })

  it('shows the first-run steps in order', async () => {
    const { container } = mount({ slices: slices(), respond: responder() })
    await flush()
    const steps = Array.from(container.querySelectorAll('[data-section="claude"] details li'))
    expect(steps.map((step) => step.textContent)).toEqual([
      'Review the permissions you want to grant Ledge in Settings.',
      'Choose Connect to Claude Code and review the settings diff.',
      'Confirm your review and select Apply.',
      'Start a new Claude Code session and check that it appears in Ledge.',
    ])
  })

  it('claudePreviewShowsDiffVerbatimAndApplyNotCalledUntilClick', async () => {
    const { actCalls, container } = mount({ slices: slices(), respond: responder() })
    await flush()
    expect(names(actCalls)).toContain('claude.install.preview')
    expect(container.querySelector('pre')).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    expect(container.querySelector('pre')!.textContent).toBe(plan().diff)
    expect(names(actCalls)).not.toContain('claude.install.apply')
    const apply = screen.getByRole('button', { name: 'Apply' }) as HTMLButtonElement
    expect(apply.disabled).toBe(true)
    fireEvent.click(apply)
    expect(names(actCalls)).not.toContain('claude.install.apply')
    fireEvent.click(screen.getByRole('checkbox', { name: 'I reviewed the diff' }))
    expect(apply.disabled).toBe(false)
    fireEvent.click(apply)
    await flush()
    expect(names(actCalls)).toContain('claude.install.apply')
  })

  it('applyCallsInstallApplyThenToastsBackupPath', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    fireEvent.click(screen.getByRole('checkbox', { name: 'I reviewed the diff' }))
    fireEvent.click(screen.getByRole('button', { name: 'Apply' }))
    await waitFor(() => expect(useToast.getState().message).toBe('Backup saved to /tmp/backup.json'))
  })

  it('cancelDiscardsPreview', async () => {
    const { actCalls, container } = mount({ slices: slices(), respond: responder() })
    await flush()
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    await flush()
    expect(container.querySelector('pre')).toBeNull()
    expect(names(actCalls)).not.toContain('claude.install.apply')
  })

  it('disconnectConfirmsThenUninstalls', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder(true) })
    await flush()
    fireEvent.click(screen.getByRole('button', { name: 'Disconnect' }))
    await flush()
    expect(names(actCalls)).not.toContain('claude.install.uninstall')
    const dialog = document.querySelector('[data-confirm]') as HTMLElement
    fireEvent.click(within(dialog).getByRole('button', { name: 'Disconnect' }))
    await flush()
    expect(names(actCalls)).toContain('claude.install.uninstall')
  })

  it('permissionRowsButtonsPerState', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    const row = (k: string) => within(screen.getByTestId(`perm-${k}`))
    expect(row('calendars').queryByRole('button')).toBeNull() // granted
    expect(row('location').queryByRole('button')).toBeNull() // unknown
    expect(row('accessibility').getByRole('button', { name: 'Open Settings' })).toBeTruthy() // denied
    expect(row('accessibility').queryByRole('button', { name: 'Request' })).toBeNull()
    fireEvent.click(row('screenRecording').getByRole('button', { name: 'Request' })) // notDetermined
    fireEvent.click(row('accessibility').getByRole('button', { name: 'Open Settings' }))
    await flush()
    expect(actCalls.filter((c) => c.name.startsWith('permissions.'))).toEqual([
      { name: 'permissions.request', params: { kind: 'screenRecording' } },
      { name: 'permissions.openSettings', params: { kind: 'accessibility' } },
    ])
  })

  it('deniedSettingsSliceRendersGate', async () => {
    mount({
      slices: slices({ settings: { rev: 1, status: 'denied', message: 'Settings unavailable', updatedAt: 1 } }),
      respond: responder(),
    })
    await flush()
    expect(screen.getByText('Settings unavailable')).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Save' })).toBeNull()
  })

  it('lanClientIsReadOnly', async () => {
    const appinfo = fx('appinfo')
    ;(appinfo.data as { client: unknown }).client = { kind: 'lan', scope: 'control' }
    const { actCalls } = mount({ slices: slices({ appinfo }), respond: responder() })
    await flush()
    expect(screen.getByText('Change settings on the Mac')).toBeTruthy()
    expect(names(actCalls)).not.toContain('claude.install.preview')
    expect((screen.getByLabelText('Approval timeout (seconds)') as HTMLInputElement).disabled).toBe(true)
    expect((screen.getByLabelText('When the timeout passes') as HTMLSelectElement).disabled).toBe(true)
    expect((screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement).disabled).toBe(true)
    expect((screen.getByRole('button', { name: 'Connect to Claude Code' }) as HTMLButtonElement).disabled).toBe(true)
    expect((screen.getByLabelText('Weather city') as HTMLSelectElement).disabled).toBe(true)
    expect((within(screen.getByTestId('perm-accessibility')).getByRole('button', { name: 'Open Settings' }) as HTMLButtonElement).disabled).toBe(true)
  })

  const picker = () => screen.getByLabelText('Weather city') as HTMLSelectElement
  const settingsWithCity = (city: { label: string; lat: number; lon: number } | undefined) => {
    const env = fx('settings')
    const data = env.data as { city?: unknown }
    if (city) data.city = city
    else delete data.city
    return env
  }

  it('pickingACitySavesItsCoordinates', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    fireEvent.change(picker(), { target: { value: 'New York' } })
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    await flush()
    const saves = actCalls.filter((c) => c.name === 'settings.set')
    expect((saves[0]!.params as { city: unknown }).city).toEqual({ label: 'New York', lat: 40.7128, lon: -74.006 })
  })

  it('noSavedCityShowsNewYorkWithoutManualFields', async () => {
    mount({ slices: slices({ settings: settingsWithCity(undefined) }), respond: responder() })
    await flush()
    expect(picker().value).toBe('New York')
    expect(screen.queryByLabelText('Latitude')).toBeNull()
    expect((screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('aSavedCityThatIsNotInTheListStaysSelected', async () => {
    mount({ slices: slices({ settings: settingsWithCity({ label: 'Reykjavík', lat: 64.15, lon: -21.94 }) }), respond: responder() })
    await flush()
    expect(picker().selectedOptions[0]!.textContent).toBe('Reykjavík')
  })

  it('otherCityShowsTheManualFields', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    fireEvent.change(picker(), { target: { value: 'other' } })
    expect((screen.getByLabelText('City label') as HTMLInputElement).value).toBe('Amsterdam')
    expect(screen.getByLabelText('Latitude')).toBeTruthy()
    expect(screen.getByLabelText('Longitude')).toBeTruthy()
  })

  // macOS cannot say whether Screen Recording or Accessibility was refused or never asked: both read "unknown".
  it('anUnknownPermissionCanStillBeOpenedInSystemSettings', async () => {
    const permissions = fx('permissions')
    const items = (permissions.data as { items: { kind: string; state: string }[] }).items
    items.find((i) => i.kind === 'screenRecording')!.state = 'unknown'
    const { actCalls } = mount({ slices: slices({ permissions }), respond: responder() })
    await flush()
    fireEvent.click(within(screen.getByTestId('perm-screenRecording')).getByRole('button', { name: 'Open Settings' }))
    await flush()
    expect(actCalls).toContainEqual({ name: 'permissions.openSettings', params: { kind: 'screenRecording' } })
  })

  it('hasDataScreenAndIncludesIpadSection', async () => {
    const { container } = mount({ slices: slices(), respond: responder() })
    await flush()
    const sec = container.querySelector('section#settings[data-screen="settings"]')
    expect(sec).toBeTruthy()
    const { sections } = await import('./sections')
    expect(sections.some((s) => s.id === 'ipad')).toBe(true)
  })
})
