import { act as rtlAct, fireEvent, screen, waitFor, within } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Session } from '../../contract'
import { ConfirmDialog } from '../../components/ConfirmDialog'
import { Toast } from '../../components/Toast'
import { ApprovalModal } from '../../components/approval/ApprovalModal'
import { useApprovalModal } from '../../components/approval/useApprovalModal'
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

test('session summary counts sessions by status', () => {
  const sessions = (['needsYou', 'working', 'working', 'done'] as const).map((status, i) => ({ ...byStatus('working'), id: `s${i}`, status }))
  renderScreen(<Claude />, { slices: slices({ claude: { ...fx('claude'), data: { sessions, approvals: [] } } }), now: NOW })
  expect(screen.getByText('1 needs you · 2 working · 1 done')).toBeTruthy()
})

test('Codex cards show activity and model, with approvals but no Claude controls', () => {
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  const { actCalls } = renderScreen(<Claude />, { slices: slices({ claude: fx('claude', 'codex') }), now: NOW })
  expect(screen.getByText('1 needs you · 1 working · 1 idle')).toBeTruthy()
  const review = card('ledge', 'needsYou')
  expect(review.classList.contains('sel')).toBe(true)
  expect(within(review).getByText('Codex')).toBeTruthy()
  expect(within(review).getByText(/gpt-5.4/)).toBeTruthy()
  expect(within(review).queryByText('Context')).toBeNull()
  expect(document.querySelector('.strip')).toBeNull()
  fireEvent.click(within(review).getByRole('button', { name: 'Review request' }))
  expect(useApprovalModal.getState().openId).toBe('appr-codex')
  useApprovalModal.getState().close()

  clickCard('docs', 'idle')
  expect(within(card('docs', 'idle')).getByText('Claude')).toBeTruthy()
  expect(screen.getByRole('button', { name: 'Run tests' })).toBeTruthy()
  clickCard('atlas', 'working')
  const build = within(card('atlas', 'working'))
  expect(build.getByText('$ swift build')).toBeTruthy()
  expect(build.getByText('Last activity')).toBeTruthy()
  expect(build.queryByRole('button')).toBeNull()
  expect(document.querySelector('.strip')).toBeNull()
  expect(actCalls).toEqual([])
})

test('Codex done sessions never offer Claude shortcuts', () => {
  const session: Session = { ...byStatus('done'), id: 'codex:done', agent: 'codex', canInject: false }
  renderScreen(<Claude />, { slices: slices({ claude: { ...fx('claude'), data: { sessions: [session], approvals: [] } } }), now: NOW })
  expect(screen.getByText('Done')).toBeTruthy()
  expect(screen.queryByRole('button')).toBeNull()
})

test('empty live sessions cover both supported agents with no prompt strip', () => {
  renderScreen(<Claude />, { slices: slices({ claude: fx('claude', 'empty') }), now: NOW })
  expect(screen.getByText('No active Claude or Codex sessions')).toBeTruthy()
  expect(document.querySelector('.strip')).toBeNull()
})

test('shows a usage row for each agent with percent used', () => {
  renderScreen(<Claude />, { slices: slices({ claude: fx('claude', 'agents'), usage: fx('usage', 'agents') }), now: NOW })
  const codexRow = screen.getByText('Codex').closest('[data-agent="codex"]') as HTMLElement
  expect(codexRow).toBeTruthy()
  expect(codexRow.textContent).toContain('5-hour')
  expect(codexRow.textContent).toContain('%')
  expect(screen.getByText('Antigravity').closest('[data-agent="antigravity"]')?.textContent).toContain('0%')
  expect(screen.getByText('Copilot').closest('[data-agent="copilot"]')?.textContent).toContain('30%')
})

test('an unreadable agent says so and never shows 0%', () => {
  renderScreen(<Claude />, { slices: slices({ claude: fx('claude', 'agents'), usage: fx('usage', 'agents') }), now: NOW })
  const grokRow = screen.getByText('Grok').closest('[data-agent="grok"]') as HTMLElement
  expect(grokRow).toBeTruthy()
  expect(grokRow.textContent).toContain("Couldn't read usage")
  expect(grokRow.textContent).not.toContain('0%')
})

test('shows as of time only when agent usage is older than 15 minutes', () => {
  const u = fx('usage', 'agents')
  const data = u.data as { agents: { agent: string; windows: { label: string; usedPct: number }[]; asOf?: number }[] }
  data.agents[0]!.asOf = NOW - 900 // exactly 15 minutes: should not show
  data.agents[2]!.asOf = NOW - 901 // older than 15 minutes: should show
  renderScreen(<Claude />, { slices: slices({ claude: fx('claude', 'agents'), usage: u }), now: NOW })
  expect(screen.getByText('Codex').closest('[data-agent="codex"]')!.textContent).not.toContain('as of')
  expect(screen.getByText('Copilot').closest('[data-agent="copilot"]')!.textContent).toMatch(/as of \d\d:\d\d/)
})

test('a request with no session card is listed and opens the popup', () => {
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  renderScreen(
    <>
      <Claude />
      <ApprovalModal />
    </>,
    { slices: slices({ claude: fx('claude', 'agents'), usage: fx('usage', 'agents') }), now: NOW },
  )
  const codexItem = screen.getByText('Codex · ledge').closest('[data-agent="codex"]') as HTMLElement
  expect(codexItem).toBeTruthy()
  expect(codexItem.textContent).toContain('Run npm test')
  fireEvent.click(within(codexItem).getByRole('button', { name: 'Review' }))
  expect(useApprovalModal.getState().openId).toBe('appr-codex')
  expect(screen.getByText('Codex · ledge wants to use exec_command')).toBeTruthy()
})

test('WaitingList hides when no approvals are pending and UsageList renders long labels', () => {
  const claude = fx('claude')
  ;(claude.data as { approvals: { state: string }[] }).approvals.forEach((a) => {
    a.state = 'allowed'
  })
  const u = fx('usage', 'agents')
  const data = u.data as { agents: { agent: string; windows: { label: string; usedPct: number }[] }[] }
  data.agents[1]!.windows = [{ label: 'Gemini Models 5-hour', usedPct: 24 }]
  renderScreen(<Claude />, { slices: slices({ claude, usage: u }), now: NOW })
  expect(document.querySelector('.waiting-list')).toBeNull()
  expect(screen.getByText('Antigravity').closest('[data-agent="antigravity"]')!.textContent).toContain('Gemini Models 5-hour 24%')
})

test('scrolls waiting list, limit card, usage list and sessions in one region above the fixed prompt strip', () => {
  const claude = fx('claude')
  const agentsClaude = fx('claude', 'agents')
  ;(claude.data as { approvals: unknown[] }).approvals = (agentsClaude.data as { approvals: unknown[] }).approvals
  renderScreen(<Claude />, { slices: slices({ claude, usage: fx('usage', 'agents') }), now: NOW })
  const section = document.getElementById('claude')!
  const scroller = section.querySelector('.claude-scroll')!
  const strip = section.querySelector('.strip')!
  expect(scroller).toBeTruthy()
  expect(strip.parentElement).toBe(section)
  expect(scroller.contains(strip)).toBe(false)
  const children = [...scroller.children]
  expect(children.map((el) => el.className)).toEqual(['w waiting-list', 'w lim', 'w usage-list', 'three'])
})
