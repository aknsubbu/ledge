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

const openCategory = (title: string) =>
  fireEvent.click(screen.getByText(title, { selector: '.set-tile-title' }).closest('button')!)
const back = () => fireEvent.click(screen.getByRole('button', { name: 'Back' }))

describe('Settings screen', () => {
  it('summarizes live categories and keeps edits available across views until discarded', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    expect(screen.getByRole('button', { name: /Permissions.*1 permission needs attention/i })).toBeTruthy()
    expect(screen.getByRole('button', { name: /AI tools.*0 of 5 tools connected/i })).toBeTruthy()
    expect(screen.queryByLabelText('Weather city')).toBeNull()
    openCategory('City')
    fireEvent.change(screen.getByLabelText('Weather city'), { target: { value: 'Paris' } })
    back()
    expect(screen.getByRole('button', { name: /City.*Paris/ })).toBeTruthy()
    expect(screen.getByText('Unsaved changes')).toBeTruthy()
    openCategory('Display')
    fireEvent.click(screen.getByRole('button', { name: 'Discard' }))
    back()
    expect(screen.getByRole('button', { name: /City.*Amsterdam/ })).toBeTruthy()
    expect(names(actCalls)).not.toContain('settings.set')
  })

  it('sectionsRenderFromFixture', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    for (const h of [
      'AI tools',
      'Permissions',
      'Display & iPad access',
      'Scan roots',
      'Pinned servers',
      'City',
      'Focus shortcuts',
      'Dock apps',
      'Display',
      'Approval',
      'Prompt templates',
    ]) {
      openCategory(h)
      expect(screen.getByRole('heading', { name: h })).toBeTruthy()
      back()
    }
    openCategory('City')
    expect((screen.getByLabelText('Weather city') as HTMLSelectElement).value).toBe('Amsterdam')
    back()
    openCategory('Pinned servers')
    expect((screen.getByLabelText('Pinned server 1 label') as HTMLInputElement).value).toBe('Vite dev')
    back()
    openCategory('Approval')
    expect((screen.getByLabelText('Approval timeout (seconds)') as HTMLInputElement).value).toBe('50')
    back()
    openCategory('Prompt templates')
    expect((screen.getByLabelText('Template 2 label') as HTMLInputElement).value).toBe('Review diff')
  })

  it('invalidFieldShowsInlineAlertAndDisablesSave', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('Approval')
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
    openCategory('Approval')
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
    openCategory('AI tools')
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
    openCategory('AI tools')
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
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    fireEvent.click(screen.getByRole('checkbox', { name: 'I reviewed the diff' }))
    fireEvent.click(screen.getByRole('button', { name: 'Apply' }))
    await waitFor(() => expect(useToast.getState().message).toBe('Backup saved to /tmp/backup.json'))
  })

  it('cancelDiscardsPreview', async () => {
    const { actCalls, container } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    await flush()
    expect(container.querySelector('pre')).toBeNull()
    expect(names(actCalls)).not.toContain('claude.install.apply')
  })

  it('disconnectConfirmsThenUninstalls', async () => {
    const { actCalls, container } = mount({ slices: slices(), respond: responder(true) })
    await flush()
    openCategory('AI tools')
    const claude = container.querySelector('[data-agent="claude"]') as HTMLElement
    fireEvent.click(within(claude).getByRole('button', { name: 'Disconnect' }))
    await flush()
    expect(names(actCalls)).not.toContain('claude.install.uninstall')
    const dialog = document.querySelector('[data-confirm]') as HTMLElement
    fireEvent.click(within(dialog).getByRole('button', { name: 'Disconnect' }))
    await flush()
    expect(actCalls).toContainEqual({ name: 'claude.install.uninstall', params: {} })
  })

  it('connecting Grok previews with agent grok', async () => {
    const { actCalls, container } = mount({
      slices: slices(),
      respond: (name, params) => {
        if (name === 'claude.install.preview' && (params as { agent?: string } | undefined)?.agent === 'grok') {
          return {
            ok: true,
            data: {
              settingsPath: '/tmp/.grok/hooks/ledge.json',
              alreadyInstalled: false,
              diff: '--- ledge.json\n+++ ledge.json\n+hook',
              changes: [],
              warnings: [],
            },
          }
        }
        return responder()(name)
      },
    })
    await flush()
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Grok' }))
    await flush()
    expect(actCalls).toContainEqual({ name: 'claude.install.preview', params: { agent: 'grok' } })
    const grok = within(container.querySelector('[data-agent="grok"]') as HTMLElement)
    expect(grok.getByText('/tmp/.grok/hooks/ledge.json')).toBeTruthy()
    expect(container.querySelector('[data-agent="grok"] pre')!.textContent).toBe(
      '--- ledge.json\n+++ ledge.json\n+hook',
    )
  })

  it("Claude's calls still send no agent", async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    fireEvent.click(screen.getByRole('checkbox', { name: 'I reviewed the diff' }))
    fireEvent.click(screen.getByRole('button', { name: 'Apply' }))
    await flush()
    const claudePreviews = actCalls.filter(
      (c) => c.name === 'claude.install.preview' && !(c.params as { agent?: string } | undefined)?.agent,
    )
    expect(claudePreviews.length).toBeGreaterThanOrEqual(2)
    for (const call of claudePreviews) {
      expect(call.params).toEqual({})
    }
    const applies = actCalls.filter((c) => c.name === 'claude.install.apply')
    expect(applies).toEqual([{ name: 'claude.install.apply', params: {} }])
  })

  it('each agent shows its note', async () => {
    const { container } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('AI tools')
    const order = Array.from(container.querySelectorAll('[data-agent]')).map((el) => el.getAttribute('data-agent'))
    expect(order).toEqual(['claude', 'codex', 'copilot', 'antigravity', 'grok'])
    const byAgent = (agent: string) => within(container.querySelector(`[data-agent="${agent}"]`) as HTMLElement)
    expect(
      byAgent('codex').getByText('Codex will ask you to trust the hook, and again whenever Ledge changes it.'),
    ).toBeTruthy()
    expect(
      byAgent('antigravity').getByText(
        'While connected, Antigravity may ask in the terminal about commands it used to run on its own, even with Ledge closed.',
      ),
    ).toBeTruthy()
    expect(
      byAgent('grok').getByText(
        'Tablet approval needs grok --always-approve. In that mode Ledge is the only thing asking.',
      ),
    ).toBeTruthy()
  })

  it('apply stays disabled until the diff is reviewed', async () => {
    const { container } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Grok' }))
    await flush()
    const claude = within(container.querySelector('[data-agent="claude"]') as HTMLElement)
    const grok = within(container.querySelector('[data-agent="grok"]') as HTMLElement)
    expect((claude.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(true)
    expect((grok.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(true)

    // Ticking Claude must not enable Grok's Apply.
    fireEvent.click(claude.getByRole('checkbox', { name: 'I reviewed the diff' }))
    expect((claude.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(false)
    expect((grok.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(true)

    // A new preview clears that agent's tick.
    fireEvent.click(claude.getByRole('button', { name: 'Cancel' }))
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Claude Code' }))
    await flush()
    const claudeAfter = within(container.querySelector('[data-agent="claude"]') as HTMLElement)
    expect((claudeAfter.getByRole('checkbox', { name: 'I reviewed the diff' }) as HTMLInputElement).checked).toBe(false)
    expect((claudeAfter.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('shows a server error only inside that agent block and sends agent on uninstall', async () => {
    const { actCalls, container } = mount({
      slices: slices(),
      respond: (name, params) => {
        const agent = (params as { agent?: string } | undefined)?.agent
        if (name === 'claude.install.preview' && agent === 'codex') {
          return { ok: false, error: { code: 'invalid', message: 'Invalid JSON in ~/.codex/hooks.json' } }
        }
        if (name === 'claude.install.preview' && agent === 'grok') {
          return { ok: true, data: plan(true) }
        }
        return responder()(name)
      },
    })
    await flush()
    openCategory('AI tools')
    const codex = within(container.querySelector('[data-agent="codex"]') as HTMLElement)
    const claude = within(container.querySelector('[data-agent="claude"]') as HTMLElement)
    const grok = within(container.querySelector('[data-agent="grok"]') as HTMLElement)
    expect(codex.getByRole('alert').textContent).toBe('Invalid JSON in ~/.codex/hooks.json')
    expect(claude.queryByRole('alert')).toBeNull()

    fireEvent.click(grok.getByRole('button', { name: 'Disconnect' }))
    await flush()
    const dialog = document.querySelector('[data-confirm]') as HTMLElement
    fireEvent.click(within(dialog).getByRole('button', { name: 'Disconnect' }))
    await flush()
    expect(actCalls).toContainEqual({ name: 'claude.install.uninstall', params: { agent: 'grok' } })
  })

  it('keeps busy and apply errors isolated per agent', async () => {
    let resolveApply!: (res: ActionResult) => void
    const { container } = mount({
      slices: slices(),
      respond: (name) => {
        if (name === 'claude.install.apply') {
          return new Promise<ActionResult>((resolve) => {
            resolveApply = resolve
          })
        }
        return responder()(name)
      },
    })
    await flush()
    openCategory('AI tools')
    fireEvent.click(screen.getByRole('button', { name: 'Connect to Copilot' }))
    await flush()
    const copilot = within(container.querySelector('[data-agent="copilot"]') as HTMLElement)
    const grok = within(container.querySelector('[data-agent="grok"]') as HTMLElement)

    fireEvent.click(copilot.getByRole('checkbox', { name: 'I reviewed the diff' }))
    fireEvent.click(copilot.getByRole('button', { name: 'Apply' }))
    expect((copilot.getByRole('button', { name: 'Apply' }) as HTMLButtonElement).disabled).toBe(true)
    expect((copilot.getByRole('button', { name: 'Cancel' }) as HTMLButtonElement).disabled).toBe(true)
    expect((grok.getByRole('button', { name: 'Connect to Grok' }) as HTMLButtonElement).disabled).toBe(false)

    resolveApply({ ok: false, error: { code: 'conflict', message: 'Config changed on disk' } })
    await flush()
    expect(copilot.getByRole('alert').textContent).toBe('Config changed on disk')
    expect(grok.queryByRole('alert')).toBeNull()
  })

  it('applies the exact preview reviewed in Settings', async () => {
    const { actCalls, container } = mount({
      slices: slices(),
      respond: (name) => name === 'claude.install.preview'
        ? { ok: true, data: { ...plan(), previewId: 'reviewed-preview' } }
        : responder()(name),
    })
    await flush()
    openCategory('AI tools')
    const row = within(container.querySelector('[data-agent="grok"]') as HTMLElement)
    fireEvent.click(row.getByRole('button', { name: 'Connect to Grok' }))
    await flush()
    fireEvent.click(row.getByRole('checkbox', { name: 'I reviewed the diff' }))
    fireEvent.click(row.getByRole('button', { name: 'Apply' }))
    await flush()
    expect(actCalls).toContainEqual({ name: 'claude.install.apply', params: { agent: 'grok', previewId: 'reviewed-preview' } })
  })

  it('permissionRowsButtonsPerState', async () => {
    const { actCalls } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('Permissions')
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
    openCategory('Approval')
    expect(screen.getByText('Change settings on the Mac')).toBeTruthy()
    expect(names(actCalls)).not.toContain('claude.install.preview')
    expect((screen.getByLabelText('Approval timeout (seconds)') as HTMLInputElement).disabled).toBe(true)
    expect((screen.getByLabelText('When the timeout passes') as HTMLSelectElement).disabled).toBe(true)
    expect((screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement).disabled).toBe(true)
    back()
    openCategory('AI tools')
    expect((screen.getByRole('button', { name: 'Connect to Claude Code' }) as HTMLButtonElement).disabled).toBe(true)
    back()
    openCategory('City')
    expect((screen.getByLabelText('Weather city') as HTMLSelectElement).disabled).toBe(true)
    back()
    openCategory('Permissions')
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
    openCategory('City')
    fireEvent.change(picker(), { target: { value: 'New York' } })
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    await flush()
    const saves = actCalls.filter((c) => c.name === 'settings.set')
    expect((saves[0]!.params as { city: unknown }).city).toEqual({ label: 'New York', lat: 40.7128, lon: -74.006 })
  })

  it('noSavedCityShowsNewYorkWithoutManualFields', async () => {
    mount({ slices: slices({ settings: settingsWithCity(undefined) }), respond: responder() })
    await flush()
    openCategory('City')
    expect(picker().value).toBe('New York')
    expect(screen.queryByLabelText('Latitude')).toBeNull()
    expect((screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('aSavedCityThatIsNotInTheListStaysSelected', async () => {
    mount({ slices: slices({ settings: settingsWithCity({ label: 'Reykjavík', lat: 64.15, lon: -21.94 }) }), respond: responder() })
    await flush()
    openCategory('City')
    expect(picker().selectedOptions[0]!.textContent).toBe('Reykjavík')
  })

  it('otherCityShowsTheManualFields', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('City')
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
    openCategory('Permissions')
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

  it('keeps custom city fields open across Back when latitude is invalid and flags City card', async () => {
    mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('City')
    fireEvent.change(picker(), { target: { value: 'other' } })
    fireEvent.change(screen.getByLabelText('Latitude'), { target: { value: '999' } })
    back()
    const cityTile = screen.getByRole('button', { name: /City.*Check highlighted fields/i })
    expect(cityTile.hasAttribute('data-attention')).toBe(true)
    openCategory('City')
    expect((screen.getByLabelText('Latitude') as HTMLInputElement).value).toBe('999')
    expect(screen.getAllByRole('alert').length).toBeGreaterThan(0)
  })

  it('adds scan root as an array when scanRoots was undefined', async () => {
    const env = fx('settings')
    delete (env.data as { scanRoots?: unknown }).scanRoots
    const { actCalls } = mount({ slices: slices({ settings: env }), respond: responder() })
    await flush()
    expect(screen.getByRole('button', { name: /Scan roots.*Default folders/i })).toBeTruthy()
    openCategory('Scan roots')
    fireEvent.click(screen.getByRole('button', { name: 'Add folder' }))
    fireEvent.change(screen.getByLabelText('Scan root 1'), { target: { value: '~/Projects' } })
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))
    await flush()
    const saves = actCalls.filter((c) => c.name === 'settings.set')
    expect(saves).toHaveLength(1)
    expect((saves[0]!.params as { scanRoots: unknown }).scanRoots).toEqual(['~/Projects'])
  })

  it('uses plain words for all permission statuses and flags agent errors on overview and row', async () => {
    const { container } = mount({
      slices: slices({ lan: { ...fx('lan'), data: { ...(fx('lan').data as object), enabled: true, tls: false } } }),
      respond: (name, params) => {
        const agent = (params as { agent?: string } | undefined)?.agent
        if (name === 'claude.install.preview' && agent === 'codex') {
          return { ok: false, error: { code: 'invalid', message: 'Invalid JSON' } }
        }
        return responder()(name)
      },
    })
    await flush()
    const toolsTile = screen.getByRole('button', { name: /AI tools.*1 tool needs attention/i })
    expect(toolsTile.hasAttribute('data-attention')).toBe(true)
    const ipadTile = screen.getByRole('button', { name: /Display & iPad access.*Unencrypted network access/i })
    expect(ipadTile.hasAttribute('data-attention')).toBe(true)
    openCategory('AI tools')
    const codexStatus = container.querySelector('[data-agent="codex"] .set-status')
    expect(codexStatus?.getAttribute('data-tone')).toBe('attention')
    back()
    openCategory('Permissions')
    const text = container.textContent ?? ''
    for (const raw of ['notDetermined', 'unknown', 'denied', 'granted']) {
      expect(text).not.toContain(raw)
    }
    expect(screen.getAllByText('Allowed').length).toBeGreaterThan(0)
    expect(screen.getByText('Blocked')).toBeTruthy()
    expect(screen.getAllByText('Not yet requested').length).toBeGreaterThan(0)
    expect(screen.getByText('Status unavailable')).toBeTruthy()
  })

  it('groups temperature units in one row and updates the City summary', async () => {
    const { container } = mount({ slices: slices(), respond: responder() })
    await flush()
    openCategory('City')
    const units = screen.getByRole('group', { name: 'Units' })
    expect(units.closest('.set-control-row')).toBeTruthy()
    expect(units.closest('.set-control-row')?.textContent).toContain('Temperature units')
    fireEvent.click(screen.getByRole('button', { name: '°F' }))
    back()
    expect(screen.getByRole('button', { name: /City.*Amsterdam · °F/i })).toBeTruthy()
    expect(container.querySelector('.set-status')?.getAttribute('data-tone')).toBe('attention')
  })
})
