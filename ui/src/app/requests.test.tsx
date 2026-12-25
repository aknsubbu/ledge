import { act as rtlAct, fireEvent, screen } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Approval, Session } from '../contract'
import { useApprovalModal } from '../components/approval/useApprovalModal'
import { useUi } from '../store/ui'
import { fx, renderScreen } from '../test/harness'
import Nav from './Nav'
import { RequestBanner } from './RequestBanner'

type ClaudeData = { sessions: Session[]; approvals: Approval[] }

const approval = (id: string, deadlineAt: number, more: Partial<Approval> = {}): Approval => ({
  ...(fx('claude').data as ClaudeData).approvals[0]!,
  id,
  deadlineAt,
  ...more,
})

function show(approvals: Approval[], sessions: Partial<Session>[] = [], status = 'ok') {
  const claude = fx('claude')
  const d = claude.data as ClaudeData
  const base = d.sessions[0]!
  d.approvals = approvals
  d.sessions = sessions.map((s) => ({ ...base, ...s }))
  claude.status = status as typeof claude.status
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  return renderScreen(
    <>
      <Nav />
      <RequestBanner />
    </>,
    { slices: { claude } as never },
  )
}

const ai = () => screen.getByRole('button', { name: 'AI' })
const banner = () => document.querySelector<HTMLButtonElement>('.req-banner')

test('the AI button counts requests, plus sessions waiting with none to answer here', () => {
  show(
    [approval('a', 100, { sessionId: 's1' }), approval('b', 200, { sessionId: 's1' }), approval('old', 50, { state: 'expired' })],
    [{ id: 's1', status: 'needsYou' }, { id: 's2', status: 'needsYou' }, { id: 's3', status: 'working' }],
  )
  expect(ai().getAttribute('aria-description')).toBe('3 waiting')
  expect(ai().querySelector('.badge')!.textContent).toBe('3')
})

test('no badge when nothing waits', () => {
  show([], [{ id: 's1', status: 'working' }])
  expect(ai().getAttribute('aria-description')).toBeNull()
  expect(ai().querySelector('.badge')).toBeNull()
})

test('the banner offers the request that runs out first', () => {
  show(
    [approval('late', 900, { tool: 'Edit' }), approval('soon', 100, { tool: 'Bash', sessionId: 's1' })],
    [{ id: 's1', project: 'ledge', status: 'needsYou' }],
  )
  expect(banner()!.textContent).toContain('Claude · ledge wants to use Bash')
  expect(banner()!.textContent).toContain('+1 more')
  fireEvent.click(banner()!)
  expect(useApprovalModal.getState().openId).toBe('soon')
})

test('a tap on the banner never decides anything', () => {
  const { actCalls } = show([approval('a', 100)])
  fireEvent.click(banner()!)
  expect(actCalls).toEqual([])
})

test('the banner stays off the AI screen, which lists the requests itself', () => {
  show([approval('a', 100)])
  rtlAct(() => useUi.getState().go('claude'))
  expect(banner()).toBeNull()
  rtlAct(() => useUi.getState().go('dev'))
  expect(banner()).not.toBeNull()
})

test('the banner leaves while the pop-up is open', () => {
  show([approval('a', 100)])
  rtlAct(() => useApprovalModal.getState().open('a'))
  expect(banner()).toBeNull()
})

test.each([
  ['nothing is pending', [approval('a', 100, { state: 'allowed' })], 'ok'],
  ['the data is stale', [approval('a', 100)], 'error'],
])('no banner when %s', (_name, approvals, status) => {
  show(approvals, [], status)
  expect(banner()).toBeNull()
})
