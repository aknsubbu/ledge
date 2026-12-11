import { act as rtlAct, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Session } from '../../contract'
import { ConfirmDialog } from '../../components/ConfirmDialog'
import { Toast } from '../../components/Toast'
import { fx, renderScreen } from '../../test/harness'
import Claude from './index'
import { SessionCard } from './SessionCard'
import { CHIP } from './logic'

const norm = (c: string) => {
  const e = document.createElement('i')
  e.style.background = c
  return e.style.background
}
const NOW = 1795694400 // fixture updatedAt
const base = () => (fx('claude').data as { sessions: Session[] }).sessions
const byStatus = (s: Session['status']) => base().find((x) => x.status === s)!
const slices = (extra: Record<string, unknown> = {}) => ({ claude: fx('claude'), usage: fx('usage'), settings: fx('settings'), ...extra }) as never
const card = (project: string, status: string) =>
  [...document.querySelectorAll<HTMLElement>('.w.s')].find((c) => c.textContent?.includes(project) && c.dataset.status === status)!
const clickCard = (project: string, status: string) => fireEvent.click(card(project, status))

test('SessionCard.chipAndButtonsPerStatus', () => {
  const expected = {
    needsYou: ['Review request'],
    working: ['Diff', 'Interrupt'],
    done: ['Summary', 'Commit'],
    idle: [],
  } as const
  for (const status of ['needsYou', 'working', 'done', 'idle'] as const) {
    const { unmount } = renderScreen(
      <SessionCard session={{ ...byStatus('working'), status }} selected={false} now={0} canAct onSelect={() => {}} onReview={() => {}} onInject={() => {}} onInterrupt={() => {}} />,
    )
    const chip = document.querySelector<HTMLElement>('.chip')!
    expect(chip.textContent).toBe(CHIP[status].text)
    expect(chip.style.background).toBe(CHIP[status].bg ? norm(CHIP[status].bg) : '')
    expect([...document.querySelectorAll('button')].map((b) => b.textContent)).toEqual([...expected[status]])
    unmount()
  }
})

test('SessionCard.nullContextPctRendersDash', () => {
  renderScreen(
    <SessionCard session={{ ...byStatus('idle') }} selected={false} now={0} canAct onSelect={() => {}} onReview={() => {}} onInject={() => {}} onInterrupt={() => {}} />,
  )
  expect(screen.getByText('Context').nextSibling!.textContent).toBe('—')
})

test('SessionCard.bodyTextIsActivity', () => {
  renderScreen(<Claude />, { slices: slices(), now: NOW })
  expect(card('ledge', 'needsYou').querySelector('pre')!.textContent).toBe('Bash: git push origin main')
})

test('SessionCard.interruptCallsClaudeInterrupt', async () => {
  const { actCalls } = renderScreen(<Claude />, { slices: slices(), now: NOW })
  fireEvent.click(within(card('dotfiles', 'working')).getByRole('button', { name: 'Interrupt' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'claude.interrupt', params: { sessionId: byStatus('working').id } }]))
})

test('PromptStrip.injectsTemplateToSelectedIdleSession', async () => {
  const { actCalls } = renderScreen(<Claude />, { slices: slices(), now: NOW })
  clickCard('scratch', 'done')
  fireEvent.click(screen.getByRole('button', { name: 'Run tests' }))
  await waitFor(() =>
    expect(actCalls).toEqual([{ name: 'claude.inject', params: { sessionId: byStatus('done').id, text: 'Run the test suite and summarise failures' } }]),
  )
})

test('custom templates with the same label send their own saved text', async () => {
  const settings = fx('settings')
  const data = settings.data as { promptTemplates: { id: string; label: string; text: string }[] }
  data.promptTemplates = [
    { id: 'tests', label: 'Explain failures', text: 'Explain the unit tests' },
    { id: 'custom', label: 'Explain failures', text: 'Explain the build errors' },
  ]
  const { actCalls } = renderScreen(<Claude />, { slices: slices({ settings }), now: NOW })
  clickCard('scratch', 'done')
  const buttons = screen.getAllByRole('button', { name: 'Explain failures' })
  fireEvent.click(buttons[1]!)
  await waitFor(() => expect(actCalls[0]?.params).toEqual({ sessionId: byStatus('done').id, text: 'Explain the build errors' }))
  expect(screen.queryByRole('button', { name: 'Run tests' })).toBeNull()
})

test('PromptStrip.workingSessionNeedsConfirmThenForceTrue', async () => {
  const { actCalls } = renderScreen(
    <>
      <Claude />
      <ConfirmDialog />
    </>,
    { slices: slices(), now: NOW },
  )
  clickCard('dotfiles', 'working')
  fireEvent.click(screen.getByRole('button', { name: 'Run tests' }))
  expect(actCalls).toEqual([])
  fireEvent.click(await screen.findByRole('button', { name: 'Send anyway' }))
  await waitFor(() =>
    expect(actCalls).toEqual([
      { name: 'claude.inject', params: { sessionId: byStatus('working').id, text: 'Run the test suite and summarise failures', force: true } },
    ]),
  )
})

test('PromptStrip.cancelConfirmSendsNothing', async () => {
  const { actCalls } = renderScreen(
    <>
      <Claude />
      <ConfirmDialog />
    </>,
    { slices: slices(), now: NOW },
  )
  clickCard('dotfiles', 'working')
  fireEvent.click(screen.getByRole('button', { name: 'Run tests' }))
  fireEvent.click(await screen.findByRole('button', { name: 'Cancel' }))
  await rtlAct(async () => {})
  expect(actCalls).toEqual([])
})

test('PromptStrip.clipboardResultToastsCopied', async () => {
  renderScreen(
    <>
      <Claude />
      <Toast />
    </>,
    { slices: slices(), now: NOW, respond: () => ({ ok: true, data: { via: 'clipboard' } }) },
  )
  clickCard('scratch', 'done')
  fireEvent.click(screen.getByRole('button', { name: 'Run tests' }))
  expect(await screen.findByText('Copied — paste into your terminal')).toBeTruthy()
})

test('PromptStrip.promptOver600BytesIsNotSent', async () => {
  const settings = fx('settings')
  ;(settings.data as { promptTemplates: { id: string; label: string; text: string }[] }).promptTemplates = [{ id: 'x', label: 'Run tests', text: 'é'.repeat(301) }]
  const { actCalls } = renderScreen(
    <>
      <Claude />
      <Toast />
    </>,
    { slices: slices({ settings }), now: NOW },
  )
  clickCard('scratch', 'done')
  fireEvent.click(screen.getByRole('button', { name: 'Run tests' }))
  expect(await screen.findByText('Prompt too long (max 600 bytes)')).toBeTruthy()
  expect(actCalls).toEqual([])
})

test('PromptStrip.dictateHidden', () => {
  renderScreen(<Claude />, { slices: slices(), now: NOW })
  expect(screen.queryByText(/Dictate/)).toBeNull()
  expect(screen.getByRole('button', { name: '+ New session' })).toBeTruthy()
})

test('Claude.viewOnlyDisablesEveryActionButton', () => {
  const appinfo = { ...fx('appinfo'), data: { ...(fx('appinfo').data as object), client: { kind: 'lan', scope: 'view' } } }
  renderScreen(<Claude />, { slices: slices({ appinfo }), now: NOW })
  clickCard('scratch', 'done')
  for (const name of ['Run tests', 'Interrupt', 'Summary']) {
    const b = screen.getAllByRole('button', { name })[0] as HTMLButtonElement
    expect(b.disabled).toBe(true)
    expect(b.title).toBe('View-only device')
  }
})

test('Claude.limitCardRendersRingAndWeekly', () => {
  renderScreen(<Claude />, { slices: slices(), now: NOW })
  expect(screen.getByText('5-hour limit')).toBeTruthy()
  expect(screen.getByText('Weekly limit')).toBeTruthy()
  expect(document.querySelector<HTMLElement>('.ring')!.style.getPropertyValue('--p')).toBe('37.5')
})

test('Claude.deniedStatusRendersGate', () => {
  renderScreen(<Claude />, { slices: slices({ claude: { ...fx('claude'), status: 'denied', data: undefined, message: 'No access' } }), now: NOW })
  expect(screen.getByText('No access')).toBeTruthy()
})

test('Claude.limitCardCountsSessionsByStatus', () => {
  const sessions = (['needsYou', 'working', 'working', 'done'] as const).map((status, i) => ({ ...byStatus('working'), id: `s${i}`, status }))
  renderScreen(<Claude />, { slices: slices({ claude: { ...fx('claude'), data: { sessions, approvals: [] } } }), now: NOW })
  expect(screen.getByText('1 needs you · 2 working · 1 done')).toBeTruthy()
})
