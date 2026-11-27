import { act, fireEvent, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { ConfirmDialog } from '../../components/ConfirmDialog'
import { fx, renderScreen } from '../../test/harness'
import type { ActionResult, RawEnvelope, SliceName } from '../../store/types'
import Screen from './index'

const withStatus = (name: SliceName, status: RawEnvelope['status']): RawEnvelope => ({ ...fx(name), status })

function renderDev(opts: Parameters<typeof renderScreen>[1] = {}) {
  return renderScreen(
    <>
      <Screen />
      <ConfirmDialog />
    </>,
    opts,
  )
}

const row = (label: string) => screen.getByText(label, { selector: 'b' }).closest('.li') as HTMLElement
const card = (title: string) => screen.getByText(title, { selector: '.l' }).closest('.w') as HTMLElement
const dialog = () => document.querySelector('[data-confirm]') as HTMLElement

async function flush() {
  await act(async () => {})
}

describe('Dev screen', () => {
  afterEach(() => {
    vi.useRealTimers()
    vi.unstubAllGlobals()
  })

  it('statTilesFromFixture', () => {
    renderDev({ slices: { system: fx('system'), procs: fx('procs'), servers: fx('servers'), repos: fx('repos') } })
    expect(screen.getByText('23%')).toBeTruthy()
    expect(screen.getByText('10 cores')).toBeTruthy()
    expect(screen.getByText('20 GB')).toBeTruthy()
    expect(screen.getByText('of 36 · pressure normal')).toBeTruthy()
    expect(screen.getByText('290.6 GB')).toBeTruthy()
    expect(screen.getByText('free of 926')).toBeTruthy()
    expect(screen.getByText('1 MB/s')).toBeTruthy()
    expect(screen.getByText('down · 82 KB up')).toBeTruthy()
  })

  it('deniedOrUnavailableSliceRendersDashNotZero', () => {
    renderDev({
      slices: {
        system: withStatus('system', 'denied'),
        procs: withStatus('procs', 'unavailable'),
        servers: withStatus('servers', 'denied'),
        repos: withStatus('repos', 'unavailable'),
      },
    })
    expect(screen.getAllByText('—').length).toBeGreaterThanOrEqual(4)
    expect(screen.queryByText(/^0%$/)).toBeNull()
    expect(screen.queryByText(/^0 (B|KB|MB|GB)$/)).toBeNull()
  })

  it('quitAsksConfirmThenTerminatesWithPidAndStartedAt', async () => {
    const { actCalls } = renderDev({ slices: { procs: fx('procs') } })
    fireEvent.click(within(row('claude')).getByRole('button', { name: 'Quit' }))
    expect(dialog().textContent).toContain('Quit claude?')
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Quit' }))
    await flush()
    expect(actCalls).toEqual([{ name: 'proc.terminate', params: { pid: 48213, startedAt: 1795690800, force: false } }])
  })

  it('quitCancelSendsNothing', async () => {
    const { actCalls } = renderDev({ slices: { procs: fx('procs') } })
    fireEvent.click(within(row('claude')).getByRole('button', { name: 'Quit' }))
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Cancel' }))
    await flush()
    expect(actCalls).toEqual([])
  })

  it('secondPressAfter3sLabelsForceAndSendsForceTrue', async () => {
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'] })
    const { actCalls } = renderDev({ slices: { procs: fx('procs') } })
    fireEvent.click(within(row('claude')).getByRole('button', { name: 'Quit' }))
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Quit' }))
    await flush()
    expect(within(row('claude')).getByRole('button', { name: 'Quit' })).toBeTruthy()
    await act(async () => {
      vi.advanceTimersByTime(3000)
    })
    fireEvent.click(within(row('claude')).getByRole('button', { name: 'Force' }))
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Force' }))
    await flush()
    expect(actCalls.at(-1)).toEqual({ name: 'proc.terminate', params: { pid: 48213, startedAt: 1795690800, force: true } })
  })

  it('nonKillableRowButtonDisabled', () => {
    renderDev({ slices: { procs: fx('procs') } })
    expect((within(row('WindowServer')).getByRole('button', { name: 'Quit' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('serversOpenStopAlwaysShown and logsAndRestartOnlyWhenCanFlags', () => {
    renderDev({ slices: { servers: fx('servers') } })
    const c = card('Servers')
    for (const label of ['Vite dev', 'API', 'node :3000']) {
      const r = within(c).getByText(label, { selector: 'b' }).closest('.li') as HTMLElement
      expect(within(r).getByRole('button', { name: 'Open' })).toBeTruthy()
      expect(within(r).getByRole('button', { name: 'Stop' })).toBeTruthy()
    }
    expect(within(row('Vite dev')).getByRole('button', { name: 'Logs' })).toBeTruthy()
    expect(within(row('Vite dev')).getByRole('button', { name: 'Restart' })).toBeTruthy()
    expect(within(row('node :3000')).queryByRole('button', { name: 'Logs' })).toBeNull()
    expect(within(row('node :3000')).queryByRole('button', { name: 'Restart' })).toBeNull()
  })

  it('logsOpensModalWithLines', async () => {
    renderDev({
      slices: { servers: fx('servers') },
      respond: (name): ActionResult =>
        name === 'server.logs' ? { ok: true, data: { lines: ['boot ok', 'listening'] } } : { ok: true },
    })
    fireEvent.click(within(row('Vite dev')).getByRole('button', { name: 'Logs' }))
    await flush()
    expect(screen.getByText('boot ok')).toBeTruthy()
    expect(screen.getByText('listening')).toBeTruthy()
  })

  it('downServerShowsDownNotUptime', () => {
    renderDev({ slices: { servers: fx('servers') } })
    expect(within(row('API')).getByText('down')).toBeTruthy()
    expect(within(row('API')).queryByText(/^up /)).toBeNull()
    expect(within(row('Vite dev')).getByText('up 1h')).toBeTruthy()
  })

  it('reposOpenAlways, pushOnlyWhenAhead and repoSubtitle', () => {
    renderDev({ slices: { repos: fx('repos') } })
    const c = card('Repos at risk')
    expect(within(c).getAllByRole('button', { name: 'Open' })).toHaveLength(3)
    expect(within(c).getAllByRole('button', { name: 'Push' })).toHaveLength(1)
    expect(within(row('ledge')).getByText('6 uncommitted · 2 unpushed · main')).toBeTruthy()
    expect(within(row('scratch')).getByText('1 uncommitted')).toBeTruthy()
    expect(within(row('dotfiles')).getByText('clean · main')).toBeTruthy()
  })

  it('pushConfirmShowsBranchAndAheadCount', async () => {
    const { actCalls } = renderDev({ slices: { repos: fx('repos') } })
    fireEvent.click(within(row('ledge')).getByRole('button', { name: 'Push' }))
    expect(dialog().textContent).toContain('Push main (2 commits ahead)?')
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Push' }))
    await flush()
    expect(actCalls).toEqual([{ name: 'repo.push', params: { path: '/Users/me/Dev/ledge' } }])
  })

  it('viewOnlyDisablesActions', () => {
    const appinfo = {
      rev: 1,
      status: 'ok',
      updatedAt: 1,
      data: { version: '1', port: 47821, displayName: 'Ledge', connectedClients: 1, client: { kind: 'lan', scope: 'view' } },
    } as unknown as RawEnvelope
    renderDev({ slices: { appinfo, procs: fx('procs') } })
    const btn = within(row('claude')).getByRole('button', { name: 'Quit' }) as HTMLButtonElement
    expect(btn.disabled).toBe(true)
    expect(btn.title).toBe('View-only device')
  })
})
