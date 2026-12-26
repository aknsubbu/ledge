import { act as rtlAct, fireEvent, screen, waitFor } from '@testing-library/react'
import { expect, test } from 'vitest'
import type { Approval, Session } from '../../contract'
import { useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import { fx, renderScreen } from '../../test/harness'
import { ApprovalModal } from './ApprovalModal'
import { useApprovalModal } from './useApprovalModal'

type ClaudeData = { sessions: Session[]; approvals: Approval[] }
const NOW = 1_800_000_000
const APPR = 'appr-7d1c4e'

async function show(
  extra: Partial<Approval>,
  opts: { appinfo?: unknown; respond?: () => Promise<ActionResult> } = {},
) {
  const claude = fx('claude')
  const approval = (claude.data as ClaudeData).approvals[0]!
  Object.assign(approval, { deadlineAt: NOW + 38 }, extra)
  const r = renderScreen(<ApprovalModal />, {
    slices: { claude, settings: fx('settings'), ...(opts.appinfo ? { appinfo: opts.appinfo } : {}) } as never,
    now: NOW,
    respond: opts.respond,
  })
  useApprovalModal.setState({ openId: undefined, deciding: undefined })
  await rtlAct(() => useApprovalModal.getState().open(APPR))
  return r
}

/** One entry per diff row: [kind, text] for each cell. */
const rows = () =>
  [...document.querySelectorAll('.ap-diff-row')].map((row) =>
    [...row.children].map((cell) => [cell.getAttribute('data-kind'), cell.textContent]),
  )
const card = () => document.querySelector('#ap .w')!
const edit = (before: string, after: string, more: Partial<Approval> = {}): Partial<Approval> => ({
  tool: 'Edit',
  summary: 'Edit a.swift',
  detail: 'Edit /Users/me/Dev/ledge/a.swift',
  changes: [{ before, after }],
  ...more,
})

test('without detail the summary is what is shown', async () => {
  await show({ detail: undefined })
  expect([...document.querySelectorAll('pre')].map((p) => p.textContent)).toEqual(['Run: git push origin main'])
})

test('a note is shown as what the agent says, apart from the command', async () => {
  await show({ detail: 'git push origin main', note: 'Publishes the branch' })
  expect(screen.getByText(/Claude says/).textContent).toContain('Publishes the branch')
  expect(document.querySelector('pre')!.textContent).toBe('git push origin main')
})

test('an edit is shown side by side', async () => {
  await show(edit('keep\nlet limit = 50\nend', 'keep\nlet limit = 80\nend'))
  expect(rows()).toEqual([
    [['same', 'keep'], ['same', 'keep']],
    [['removed', 'let limit = 50'], ['added', 'let limit = 80']],
    [['same', 'end'], ['same', 'end']],
  ])
  expect(screen.getByText('Before')).toBeTruthy()
  expect(screen.getByText('After')).toBeTruthy()
  expect(document.querySelector('pre')!.textContent).toBe('Edit /Users/me/Dev/ledge/a.swift')
  expect(card().classList.contains('wide')).toBe(true)
})

// wireframe.css hides every <section> that is not the screen being shown, and jsdom would not notice.
test('the change block is not an element the screen styles hide', async () => {
  await show(edit('a', 'b'))
  expect(document.querySelector('#ap section')).toBeNull()
})

test('added lines leave the other side empty and keep the rest lined up', async () => {
  await show(edit('x\ny', 'x\nnew 1\nnew 2\ny'))
  expect(rows()).toEqual([
    [['same', 'x'], ['same', 'x']],
    [['empty', ''], ['added', 'new 1']],
    [['empty', ''], ['added', 'new 2']],
    [['same', 'y'], ['same', 'y']],
  ])
})

test('removing everything shows only the removed side', async () => {
  await show(edit('gone 1\ngone 2', ''))
  expect(rows()).toEqual([
    [['removed', 'gone 1'], ['empty', '']],
    [['removed', 'gone 2'], ['empty', '']],
  ])
})

test('indentation is kept', async () => {
  await show(edit('  a', '    a'))
  expect(rows()).toEqual([[['removed', '  a'], ['added', '    a']]])
})

test('a line with a replaced character is never shown as unchanged', async () => {
  await show(edit('a\uFFFDb', 'a\uFFFDb'))
  expect(rows()).toEqual([[['removed', 'a\uFFFDb'], ['added', 'a\uFFFDb']]])
})

test('several edits are numbered, and replace-all is called out', async () => {
  await show(edit('', '', { changes: [{ before: 'a', after: 'b' }, { before: 'c', after: 'd', everyMatch: true }] }))
  expect(document.querySelectorAll('.ap-diff')).toHaveLength(2)
  expect(screen.getByText(/Change 1 of 2/)).toBeTruthy()
  expect(screen.getByText(/Change 2 of 2/)).toBeTruthy()
  expect(screen.getAllByText(/every match/i)).toHaveLength(1)
})

test.each(['Write', 'NotebookEdit'])('%s shows what will be written, with no before side', async (tool) => {
  await show(edit('', 'hello\nworld', { tool }))
  expect(screen.getByText(/Will be written/)).toBeTruthy()
  expect(screen.queryByText('Before')).toBeNull()
  expect(rows()).toEqual([[['added', 'hello']], [['added', 'world']]])
})

test('a long change says how much there is to scroll', async () => {
  await show(edit('', Array.from({ length: 30 }, (_, i) => `line ${i}`).join('\n'), { tool: 'Write' }))
  expect(screen.getByText(/30 lines/)).toBeTruthy()
})

test('a request without changes is not widened', async () => {
  await show({})
  expect(card().classList.contains('wide')).toBe(false)
  expect(document.querySelector('.ap-diff')).toBeNull()
})

test('replaced characters raise the alert', async () => {
  await show(edit('a', 'b', { detail: 'Edit /p/a\n⚠ unprintable characters replaced — changes may look identical' }))
  expect(screen.getByRole('alert').textContent).toContain('Check it in the terminal')
})

test('one rule is named on the session button', async () => {
  const { actCalls } = await show({ sessionScope: ['Bash(date:*)'] })
  fireEvent.click(screen.getByRole('button', { name: 'Allow Bash(date:*) for this session' }))
  await waitFor(() =>
    expect(actCalls).toEqual([{ name: 'claude.decide', params: { approvalId: APPR, decision: 'allowSession' } }]),
  )
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
})

test('several rules are all named on the session button', async () => {
  await show({ sessionScope: ['Bash(npm test:*)', 'all file edits'] })
  const button = screen.getByRole('button', { name: /for this session/ })
  expect(button.textContent).toContain('Bash(npm test:*)')
  expect(button.textContent).toContain('all file edits')
})

test('the session button sits after Deny and Allow once', async () => {
  await show({ sessionScope: ['all file edits'] })
  expect(screen.getAllByRole('button').map((b) => b.textContent)).toEqual([
    'Deny',
    'Allow once',
    'Allow all file edits for this session',
    'Deny with a note…',
  ])
})

test('no session button unless one is offered', async () => {
  await show({})
  expect(screen.getAllByRole('button').map((b) => b.textContent)).toEqual(['Deny', 'Allow once', 'Deny with a note…'])
})

test('a view-only device cannot use the session button', async () => {
  const appinfo = { ...fx('appinfo'), data: { ...(fx('appinfo').data as object), client: { kind: 'lan', scope: 'view' } } }
  await show({ sessionScope: ['all file edits'] }, { appinfo })
  const button = screen.getByRole('button', { name: /for this session/ }) as HTMLButtonElement
  expect(button.disabled).toBe(true)
  expect(button.title).toBe('View-only device')
})

const noteLink = () => screen.getByRole('button', { name: 'Deny with a note…' })
const noteBox = () => screen.getByRole('textbox') as HTMLInputElement
const type = (value: string) => fireEvent.change(noteBox(), { target: { value } })
const serverSays = (change: (data: ClaudeData) => void) => {
  const claude = structuredClone(useStore.getState().slices.claude!)
  change(claude.data as ClaudeData)
  return rtlAct(() => useStore.setState((s) => ({ slices: { ...s.slices, claude } })))
}

test('the note box opens from a link and takes the cursor', async () => {
  await show({})
  expect(screen.queryByRole('textbox')).toBeNull()
  fireEvent.click(noteLink())
  expect(document.activeElement).toBe(noteBox())
  expect(noteBox().maxLength).toBe(500)
  expect(screen.getByRole('button', { name: 'Send' }).hasAttribute('disabled')).toBe(true)
})

test('a note goes with the deny', async () => {
  const { actCalls } = await show({})
  fireEvent.click(noteLink())
  type('  use pnpm instead ')
  fireEvent.click(screen.getByRole('button', { name: 'Send' }))
  await waitFor(() =>
    expect(actCalls).toEqual([
      { name: 'claude.decide', params: { approvalId: APPR, decision: 'deny', note: 'use pnpm instead' } },
    ]),
  )
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
})

test('plain Deny stays one tap and sends no note, even with one typed', async () => {
  const { actCalls } = await show({})
  fireEvent.click(noteLink())
  type('not this')
  fireEvent.click(screen.getByRole('button', { name: 'Deny' }))
  await waitFor(() => expect(actCalls).toEqual([{ name: 'claude.decide', params: { approvalId: APPR, decision: 'deny' } }]))
})

test.each(['expired', 'resolvedElsewhere'] as const)('a typed note survives the request becoming %s', async (state) => {
  const { actCalls } = await show({})
  fireEvent.click(noteLink())
  type('use pnpm instead')
  await serverSays((d) => void (d.approvals[0]!.state = state))
  expect(noteBox().value).toBe('use pnpm instead')
  expect(screen.getByRole('alert').textContent).toContain('not sent')
  for (const name of ['Deny', 'Allow once', 'Send']) expect(screen.queryByRole('button', { name })).toBeNull()
  // The Mac drops an ended request a few seconds later.
  await serverSays((d) => void (d.approvals = []))
  expect(noteBox().value).toBe('use pnpm instead')
  fireEvent.click(screen.getByRole('button', { name: 'Close' }))
  expect(useApprovalModal.getState().openId).toBeUndefined()
  expect(actCalls).toEqual([])
})

test('an ended request with nothing typed still closes itself', async () => {
  await show({})
  fireEvent.click(noteLink())
  await serverSays((d) => void (d.approvals[0]!.state = 'expired'))
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
})

test('a note does not follow you to another request', async () => {
  await show({})
  fireEvent.click(noteLink())
  type('use pnpm instead')
  await rtlAct(() => useApprovalModal.getState().close())
  await rtlAct(() => useApprovalModal.getState().open(APPR))
  expect(screen.queryByRole('textbox')).toBeNull()
})

// The Mac publishes the new state before its reply arrives.
test.each([
  ['Allow once', 'allowed'],
  ['Deny', 'denied'],
  ['Send', 'denied'],
] as const)('pressing %s raises no alarm while the answer is on its way', async (button, state) => {
  let reply = () => {}
  const held = new Promise<void>((resolve) => (reply = resolve))
  await show({}, { respond: () => held.then(() => ({ ok: true as const, data: {} })) })
  fireEvent.click(noteLink())
  type('use pnpm instead')
  fireEvent.click(screen.getByRole('button', { name: button }))
  await serverSays((d) => void (d.approvals[0]!.state = state))
  expect(screen.queryByRole('alert')).toBeNull()
  await rtlAct(async () => reply())
  await waitFor(() => expect(useApprovalModal.getState().openId).toBeUndefined())
})
