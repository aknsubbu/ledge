import { useEffect, useRef, useState } from 'react'
import type { SettingsSlice } from '../../contract'
import { act, useSlice, useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import {
  applyEdit, at, changedKeys, draftErrors, equal, overlay, tidy, type Edits, type SettingsDraft,
} from './draft'
import type { ValidationError } from './validate'

// The fields a list row needs before it can be saved ('' is the row itself).
const NEEDS: Record<string, string[]> = {
  '/dock': [''], '/scanRoots': [''], '/promptTemplates': ['label', 'text'], '/pinnedServers': ['key', 'label'],
}

// What stands behind a row of an edited list: the row the Mac holds or, for one added here and not yet sent, how it
// looked when added. Only a row of the second kind may be left out of a save; only Remove removes the other.
type Slot = { was?: unknown; added?: unknown }
type Slots = Record<string, Slot[]>

const field = (row: unknown, name: string) =>
  String((name ? (row as Record<string, unknown> | undefined)?.[name] : row) ?? '').trim()

const untouched = (slot: Slot | undefined, row: unknown) =>
  slot !== undefined && slot.was === undefined && equal(slot.added, row)

function rowErrors(draft: SettingsSlice, slots: Slots): ValidationError[] {
  return Object.entries(NEEDS).flatMap(([root, needs]) => {
    const list = (at(draft, root) ?? []) as unknown[]
    const blank = list.map((row, i) => untouched(slots[root]?.[i], row))
    return list.flatMap((row, i) => {
      if (blank[i]) return []
      const slot = slots[root]?.[i]
      // A saved row that hasn't changed is left alone, whatever it holds.
      const errors = !slot || equal(slot.was, row) ? [] : needs.filter((name) => !field(row, name))
        .map((name) => ({ path: [root, i, name].filter((part) => part !== '').join('/'),
          message: 'Needed before this can be saved.' }))
      if (root === '/pinnedServers' &&
          list.some((other, j) => j !== i && !blank[j] && field(other, 'key') === field(row, 'key'))) {
        errors.push({ path: `${root}/${i}/key`, message: 'Another server already uses this key.' })
      }
      return errors
    })
  })
}

// What can be sent now. A new row that isn't ready stays on screen only; a saved row with something wrong goes as
// the Mac holds it, so the rest of its list is still saved. `whole` names the edits that went as they are, and
// `accepted` the rows the Mac will hold if the save works.
function sendable(base: SettingsSlice, edits: Edits, slots: Slots) {
  const ready: Edits = {}
  const whole: string[] = []
  const accepted: [Slot, unknown][] = []
  const problems = (root: string, value: unknown, using: Slots) => {
    const trial = overlay(base, { [root]: value })
    return [...draftErrors(trial, changedKeys(base, trial)), ...rowErrors(trial, using)]
      .filter((e) => e.path === root || e.path.startsWith(`${root}/`))
  }
  for (const [root, value] of Object.entries(edits)) {
    let next = value
    const kept: Slot[] = []
    const going: [Slot, unknown][] = []
    if (root in NEEDS && Array.isArray(value)) {
      const errors = problems(root, value, slots)
      next = value.flatMap((row, i) => {
        const slot = slots[root]?.[i] ?? { was: row }
        const wrong = errors.some((e) => e.path === `${root}/${i}` || e.path.startsWith(`${root}/${i}/`))
        if (slot.was === undefined && (wrong || untouched(slot, row))) return []
        const out = wrong ? slot.was : row
        kept.push(slot)
        going.push([slot, out])
        return [out]
      })
    }
    if (problems(root, next, { ...slots, [root]: kept }).length) continue
    ready[root] = next
    accepted.push(...going)
    if (equal(next, value)) whole.push(root)
  }
  return { payload: tidy(overlay(base, ready), ready), whole, accepted }
}

const isTyping = (el: Element | null) =>
  el instanceof HTMLTextAreaElement || (el instanceof HTMLInputElement && ['text', 'number', 'date'].includes(el.type))

/** A settings draft with no Save button: changes are sent as they are made, one request at a time. */
export function useAutoSaveDraft(): SettingsDraft {
  const live = useSlice('settings').data!
  const [edits, setEdits] = useState<Edits>({})
  const rev = useStore((s) => s.slices.settings?.rev ?? 0)
  // `rev` is the revision by which the Mac's updates include this value.
  const [saved, setSaved] = useState<{ rev: number; value: SettingsSlice }>()
  const [slots, setSlots] = useState<Slots>({})
  const [saving, setSaving] = useState(false)
  // Queued saves run after later renders, so they read these and not what one render closed over.
  const editsRef = useRef(edits)
  const savedRef = useRef(saved)
  const slotsRef = useRef(slots)
  const queue = useRef(Promise.resolve<ActionResult>({ ok: true }))

  const latest = () => (useStore.getState().slices.settings?.data as SettingsSlice | undefined) ?? live
  const latestRev = () => useStore.getState().slices.settings?.rev ?? 0
  // The last value the Mac accepted, until its updates catch up. An update from before it must not undo it.
  const confirmed = (now: SettingsSlice) =>
    savedRef.current && latestRev() < savedRef.current.rev ? savedRef.current.value : now

  function update(next: Edits) {
    editsRef.current = next
    setEdits(next)
  }

  function keep(next: Slots) {
    slotsRef.current = next
    setSlots(next)
  }

  const base = saved && rev < saved.rev ? saved.value : live
  const draft = overlay(base, edits)
  const changed = changedKeys(base, draft)
  const errors = [...draftErrors(draft, changed), ...rowErrors(draft, slots)]

  async function send(): Promise<ActionResult> {
    const now = latest()
    const from = confirmed(now)
    // Nothing is in flight here, so only here can an edit that matches the confirmed value be dropped.
    const sent = Object.fromEntries(
      Object.entries(editsRef.current).filter(([root, value]) => !equal(value, at(from, root))))
    if (Object.keys(sent).length !== Object.keys(editsRef.current).length) update(sent)
    const { payload, whole, accepted } = sendable(from, sent, slotsRef.current)
    if (equal(payload, from)) return { ok: true }
    setSaving(true)
    const sentRev = latestRev()
    const result = await act('settings.set', payload)
    if (result.ok) {
      savedRef.current = { rev: Math.max(savedRef.current?.rev ?? 0, sentRev) + 1, value: payload }
      // Rows are matched by their record, not their place: some may have moved while this was in flight.
      const held = new Map(accepted)
      keep(Object.fromEntries(Object.entries(slotsRef.current).map(([list, rows]) =>
        [list, rows.map((slot) => (held.has(slot) ? { was: held.get(slot) } : slot))])))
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
    set: (path, value) => {
      const from = confirmed(latest())
      const [, name, index, inside] = path.split('/')
      const list = `/${name}`
      if (list in NEEDS && index !== undefined) {
        const rows: Slot[] = list in editsRef.current ? [...slotsRef.current[list]!]
          : ((at(from, list) ?? []) as unknown[]).map((was) => ({ was }))
        const i = Number(index)
        if (inside === undefined && value === undefined) rows.splice(i, 1)
        else rows[i] ??= { added: value }
        keep({ ...slotsRef.current, [list]: rows })
      }
      update(applyEdit(from, editsRef.current, path, value, false))
    },
    errors,
    changed,
    dirty: changed.length > 0,
    saving,
    save,
    discard: () => update({}),
  }
}
