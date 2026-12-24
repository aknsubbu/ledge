import { useEffect, useRef, useState } from 'react'
import type { SettingsSlice } from '../../contract'
import { act, useSlice, useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import {
  applyEdit, at, changedKeys, draftErrors, equal, overlay, tidy, type Edits, type SettingsDraft,
} from './draft'
import type { ValidationError } from './validate'

// The fields a list row needs before it can be saved ('' is the row itself), and the ones that show someone has
// typed in it. A new server already has a key and a port, so those don't count.
const NEEDS: Record<string, string[]> = {
  '/dock': [''], '/scanRoots': [''], '/promptTemplates': ['label', 'text'], '/pinnedServers': ['key', 'label'],
}
const TYPED: Record<string, string[]> = {
  '/dock': [''], '/scanRoots': [''], '/promptTemplates': ['label', 'text'],
  '/pinnedServers': ['label', 'cwd', 'startCommand', 'logPath'],
}
// What a saved row is known by: emptying one of these is an edit to hold back, not a blank row.
const ID: Record<string, string> = { '/promptTemplates': 'id', '/pinnedServers': 'key' }

const field = (row: unknown, name: string) =>
  String((name ? (row as Record<string, unknown> | undefined)?.[name] : row) ?? '').trim()

function isBlank(root: string, row: unknown, saved: unknown[]): boolean {
  if (TYPED[root]!.some((name) => field(row, name))) return false
  const id = ID[root]
  return !id || !saved.some((other) => field(other, id) === field(row, id))
}

function rowErrors(draft: SettingsSlice, base: SettingsSlice): ValidationError[] {
  return Object.entries(NEEDS).flatMap(([root, needs]) => {
    const saved = (at(base, root) ?? []) as unknown[]
    const rows = ((at(draft, root) ?? []) as unknown[])
      .map((row, i) => ({ row, i, blank: isBlank(root, row, saved) }))
    return rows.flatMap(({ row, i, blank }) => {
      if (blank) return []
      const errors = saved.some((other) => equal(other, row)) ? [] : needs.filter((name) => !field(row, name))
        .map((name) => ({ path: [root, i, name].join('/'), message: 'Needed before this can be saved.' }))
      if (root === '/pinnedServers' &&
          rows.some((other) => other.i !== i && !other.blank && field(other.row, 'key') === field(row, 'key'))) {
        errors.push({ path: `${root}/${i}/key`, message: 'Another server already uses this key.' })
      }
      return errors
    })
  })
}

// What can be sent now: every edit with nothing wrong under it. A blank row stays on screen only, so its list is
// sent without it. `whole` names the edits that went as they are.
function sendable(base: SettingsSlice, edits: Edits): { payload: SettingsSlice; whole: string[] } {
  const ready: Edits = {}
  const whole: string[] = []
  for (const [root, value] of Object.entries(edits)) {
    const saved = (at(base, root) ?? []) as unknown[]
    const rows = root in NEEDS && Array.isArray(value) ? value.filter((row) => !isBlank(root, row, saved)) : undefined
    const trial = overlay(base, { [root]: rows ?? value })
    const wrong = [...draftErrors(trial, changedKeys(base, trial)), ...rowErrors(trial, base)]
    if (wrong.some((e) => e.path === root || e.path.startsWith(`${root}/`))) continue
    ready[root] = rows ?? value
    if (!rows || rows.length === (value as unknown[]).length) whole.push(root)
  }
  return { payload: tidy(overlay(base, ready), ready), whole }
}

const isTyping = (el: Element | null) =>
  el instanceof HTMLTextAreaElement || (el instanceof HTMLInputElement && ['text', 'number', 'date'].includes(el.type))

/** A settings draft with no Save button: changes are sent as they are made, one request at a time. */
export function useAutoSaveDraft(): SettingsDraft {
  const live = useSlice('settings').data!
  const [edits, setEdits] = useState<Edits>({})
  const [saved, setSaved] = useState<{ previous: SettingsSlice; value: SettingsSlice }>()
  const [saving, setSaving] = useState(false)
  // Queued saves run after later renders, so they read these and not what one render closed over.
  const editsRef = useRef(edits)
  const savedRef = useRef(saved)
  const queue = useRef(Promise.resolve<ActionResult>({ ok: true }))

  const latest = () => (useStore.getState().slices.settings?.data as SettingsSlice | undefined) ?? live
  // The last value the Mac accepted, until its update arrives.
  const confirmed = (now: SettingsSlice) => savedRef.current?.previous === now ? savedRef.current.value : now

  function update(next: Edits) {
    editsRef.current = next
    setEdits(next)
  }

  const base = saved?.previous === live ? saved.value : live
  const draft = overlay(base, edits)
  const changed = changedKeys(base, draft)
  const errors = [...draftErrors(draft, changed), ...rowErrors(draft, base)]

  async function send(): Promise<ActionResult> {
    const now = latest()
    const from = confirmed(now)
    // Nothing is in flight here, so only here can an edit that matches the confirmed value be dropped.
    const sent = Object.fromEntries(
      Object.entries(editsRef.current).filter(([root, value]) => !equal(value, at(from, root))))
    if (Object.keys(sent).length !== Object.keys(editsRef.current).length) update(sent)
    const { payload, whole } = sendable(from, sent)
    if (equal(payload, from)) return { ok: true }
    setSaving(true)
    const result = await act('settings.set', payload)
    if (result.ok) {
      savedRef.current = { previous: now, value: payload }
      setSaved(savedRef.current)
      const next = { ...editsRef.current }
      for (const root of whole) if (equal(next[root], sent[root])) delete next[root]
      update(next)
    }
    setSaving(false)
    return result
  }

  // With nothing pending nothing is queued: a queued save would pick up text typed before it runs.
  function save(): Promise<ActionResult> {
    if (Object.keys(editsRef.current).length) queue.current = queue.current.then(send)
    return queue.current
  }

  // Text is saved when the field is left (the window calls `save`); everything else, at once.
  useEffect(() => {
    if (!isTyping(document.activeElement)) void save()
    // Only a new edit may start a save: depending on `save` would retry a failed one on every render.
    // oxlint-disable-next-line react-hooks/exhaustive-deps
  }, [edits])

  return {
    draft,
    set: (path, value) => update(applyEdit(confirmed(latest()), editsRef.current, path, value, false)),
    errors,
    changed,
    dirty: changed.length > 0,
    saving,
    save,
    discard: () => update({}),
  }
}
