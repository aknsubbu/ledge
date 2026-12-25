import { act as rtlAct, fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Approval, Session, SettingsSlice } from '../../contract'
import { useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import { Toast } from '../Toast'
import { fx, renderScreen } from '../../test/harness'
import { ApprovalModal } from './ApprovalModal'
import { decide, useApprovalModal } from './useApprovalModal'

type ClaudeData = { sessions: Session[]; approvals: Approval[] }
const NOW = 1_800_000_000
const APPR = 'appr-7d1c4e'

function setup(opts: { onTimeout?: SettingsSlice['onApprovalTimeout']; respond?: (n: string, p: unknown) => ActionResult; appinfo?: unknown } = {}) {
  const claude = fx('claude')
  const d = claude.data as ClaudeData
  d.approvals[0]!.deadlineAt = NOW + 38
  const settings = fx('settings')
  if (opts.onTimeout) (settings.data as SettingsSlice).onApprovalTimeout = opts.onTimeout
  const r = renderScreen(
    <>
      <ApprovalModal />
      <Toast />
    </>,
    { slices: { claude, settings, ...(opts.appinfo ? { appinfo: opts.appinfo } : {}) } as never, now: NOW, respond: opts.respond },
  )
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  return r
}
const open = () => rtlAct(() => useApprovalModal.getState().open(APPR))
const setState = (state: Approval['state'] | 'gone') =>
  rtlAct(() => {
    const c = structuredClone(useStore.getState().slices.claude!)
    const d = c.data as ClaudeData
    if (state === 'gone') d.approvals = []
    else d.approvals[0]!.state = state
    useStore.setState({ slices: { ...useStore.getState().slices, claude: c } })
  })

test('Approval.showsTheRequestOnceWithCwdAndCountdown', async () => {
  setup()
  await open()
  expect(screen.getByText(/ledge wants to use /).textContent).toContain('wants to use')
  expect([...document.querySelectorAll('pre')].map((p) => p.textContent)).toEqual(['git push origin main']) // full request, once
  expect(screen.queryByText('Run: git push origin main')).toBeNull()
  expect(screen.getByText('cwd: /Users/me/Dev/ledge')).toBeTruthy()
  expect(screen.getByText('falls back to your terminal in 38s')).toBeTruthy()
})

test('Approval.denyCopyWhenOnApprovalTimeoutDeny', async () => {
  setup({ onTimeout: 'deny' })
  await open()
  expect(screen.getByText('auto-deny in 38s')).toBeTruthy()
})

test('Approval.allowOnceCallsDecideWithApprovalId', async () => {
  const { actCalls } = setup()
  await open()
  fireEvent.click(screen.getByRole('button', { name: 'Allow once' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'claude.decide', params: { approvalId: APPR, decision: 'allow' } }]))
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
})

test('Approval.denyCallsDecide', async () => {
  const { actCalls } = setup()
  await open()
  fireEvent.click(screen.getByRole('button', { name: 'Deny' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'claude.decide', params: { approvalId: APPR, decision: 'deny' } }]))
})

test('Approval.closesWithAnsweredElsewhereToastWhenStateLeavesPending', async () => {
  setup()
  await open()
  await setState('resolvedElsewhere')
  expect(await screen.findByText('Answered elsewhere')).toBeTruthy()
  expect(useApprovalModal.getState().openId).toBeUndefined()
})

test('Approval.closesWhenApprovalDisappears', async () => {
  setup()
  await open()
  await setState('gone')
  expect(await screen.findByText('Answered elsewhere')).toBeTruthy()
})

test('Approval.clickIgnoredWhenApprovalNoLongerPending', async () => {
  const { actCalls } = setup()
  await setState('allowed')
  expect(await decide(APPR, 'allow')).toEqual({ ignored: true })
  expect(await decide('missing', 'deny')).toEqual({ ignored: true })
  expect(actCalls).toEqual([])
})

test('Approval.invalidStateErrorClosesModal', async () => {
  const { actCalls } = setup({ respond: () => ({ ok: false, error: { code: 'invalidState', message: 'Request is no longer pending' } }) })
  await open()
  fireEvent.click(screen.getByRole('button', { name: 'Allow once' }))
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
  expect(actCalls).toHaveLength(1)
})

test('Approval.viewOnlyDisablesButtons', async () => {
  const appinfo = { ...fx('appinfo'), data: { ...(fx('appinfo').data as object), client: { kind: 'lan', scope: 'view' } } }
  setup({ appinfo })
  await open()
  for (const name of ['Deny', 'Allow once']) {
    const b = screen.getByRole('button', { name }) as HTMLButtonElement
    expect(b.disabled).toBe(true)
    expect(b.title).toBe('View-only device')
  }
})

test('Approval.warnsWhenDetailIsTruncatedOrSymlinked', async () => {
  setup()
  const c = structuredClone(useStore.getState().slices.claude!)
  ;(c.data as ClaudeData).approvals[0]!.detail =
    'x\n… [TRUNCATED: 5 more characters not shown. Review in the terminal before allowing]'
  useStore.setState({ slices: { ...useStore.getState().slices, claude: c } })
  await open()
  expect(screen.getByRole('alert').textContent).toContain('Check it in the terminal')
})

test.each([
  '⚠ SANDBOX DISABLED for this command\nls',
  '⚠ 30 lines — scroll to read all\nls',
  '⚠ target path not identified: read the input below',
  '⚠ the target list may be incomplete: read the input below',
])('the popup raises an alert for %j', async (detail) => {
  setup()
  const c = structuredClone(useStore.getState().slices.claude!)
  ;(c.data as ClaudeData).approvals[0]!.detail = detail
  useStore.setState({ slices: { ...useStore.getState().slices, claude: c } })
  await open()
  expect(screen.getByRole('alert').textContent).toContain('Check it in the terminal')
})

test('the popup names the agent', async () => {
  const claude = fx('claude', 'agents')
  const d = claude.data as ClaudeData
  d.approvals[0]!.deadlineAt = NOW + 38
  renderScreen(<ApprovalModal />, { slices: { claude, settings: fx('settings') } as never, now: NOW })
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  await rtlAct(() => useApprovalModal.getState().open('appr-codex'))
  expect(screen.getByText('Codex · ledge wants to use exec_command')).toBeTruthy()
})

test('a Grok request says it will be denied', async () => {
  const claude = fx('claude', 'agents')
  const d = claude.data as ClaudeData
  d.approvals[1]!.deadlineAt = NOW + 42
  renderScreen(<ApprovalModal />, { slices: { claude, settings: fx('settings') } as never, now: NOW })
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  await rtlAct(() => useApprovalModal.getState().open('appr-grok'))
  expect(screen.getByText(/denied in \d+s/)).toBeTruthy()
  expect(document.body.textContent).not.toContain('terminal')
})
