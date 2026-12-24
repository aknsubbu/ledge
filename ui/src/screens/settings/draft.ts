import { useState } from 'react'
import type { SettingsSlice } from '../../contract'
import { act, toast, useSlice, useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import { validateSettings, type ValidationError } from './validate'

export type SettingsDraft = {
  draft: SettingsSlice
  set: (path: string, value: unknown) => void
  errors: ValidationError[]
  changed: (keyof SettingsSlice)[]
  discard: () => void
  saving: boolean
  dirty: boolean
  save: () => Promise<ActionResult>
}

export const equal = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)

// Immutable write at a JSON-pointer path ("/city/lat", "/dock/2"); undefined removes the key.
export function setIn(node: unknown, keys: string[], value: unknown): unknown {
  if (keys.length === 0) return value
  const [k, ...rest] = keys as [string, ...string[]]
  if (Array.isArray(node) || (node === undefined && /^\d+$/.test(k))) {
    const next = [...(node ?? [])]
    const i = Number(k)
    if (rest.length === 0 && value === undefined) next.splice(i, 1)
    else next[i] = setIn(next[i], rest, value)
    return next
  }
  const obj = { ...((node as Record<string, unknown> | undefined) ?? {}) }
  if (rest.length === 0 && value === undefined) delete obj[k]
  else obj[k] = setIn(obj[k], rest, value)
  return obj
}

/** Pending changes, keyed by the part of the settings they replace ("/dock", "/lan/tls"). */
export type Edits = Record<string, unknown>

export function at(settings: SettingsSlice, root: string): unknown {
  return root.split('/').slice(1).reduce<unknown>(
    (node, key) => (node as Record<string, unknown> | undefined)?.[key], settings)
}

export function overlay(base: SettingsSlice, edits: Edits): SettingsSlice {
  return Object.entries(edits).reduce((result, [path, value]) =>
    setIn(result, path.split('/').slice(1), value) as SettingsSlice, base)
}

// `forget` drops an edit that puts a value back to `base`.
export function applyEdit(base: SettingsSlice, edits: Edits, path: string, value: unknown, forget = true): Edits {
  const keys = path.split('/').slice(1)
  // Lists are edited as a unit. Keep LAN overrides separate so pairing and mode
  // changes received from the Mac stay live while editing certificate paths.
  const parts = keys[0] === 'lan' ? keys.slice(0, 2) : keys.slice(0, 1)
  const root = '/' + parts.join('/')
  const next = { ...edits }
  const updated = setIn(at(overlay(base, edits), root), keys.slice(parts.length), value)
  if (forget && equal(updated, at(base, root))) delete next[root]
  else next[root] = updated
  return next
}

export function changedKeys(base: SettingsSlice, draft: SettingsSlice): (keyof SettingsSlice)[] {
  return (Object.keys({ ...base, ...draft }) as (keyof SettingsSlice)[])
    .filter((key) => !equal(base[key], draft[key]))
}

export function draftErrors(draft: SettingsSlice, changed: (keyof SettingsSlice)[]): ValidationError[] {
  const check = validateSettings(draft)
  const errors = check.ok ? [] : check.errors
  if (changed.includes('countdown') && draft.countdown && !draft.countdown.label.trim()) {
    errors.push({ path: '/countdown/label', message: 'Enter a label for the countdown.' })
  }
  const tls = draft.lan?.tls
  if (tls && Boolean(tls.certPath.trim()) !== Boolean(tls.keyPath.trim())) {
    errors.push({ path: '/lan/tls', message: 'Enter both paths, or clear both to turn off HTTPS.' })
  }
  return errors
}

// Hostnames and HTTPS paths are typed as free text, so what is sent is trimmed.
export function tidy(payload: SettingsSlice, edits: Edits): SettingsSlice {
  if (payload.lan && '/lan/hostnames' in edits) {
    payload.lan.hostnames = payload.lan.hostnames.map((name) => name.trim()).filter(Boolean)
  }
  if (payload.lan?.tls && '/lan/tls' in edits) {
    const { certPath, keyPath } = payload.lan.tls
    if (certPath.trim() && keyPath.trim()) {
      payload.lan.tls = { certPath: certPath.trim(), keyPath: keyPath.trim() }
    } else delete payload.lan.tls
  }
  return payload
}

export function useSettingsDraft(): SettingsDraft {
  const live = useSlice('settings').data!
  const [saved, setSaved] = useState<{ previous: SettingsSlice; value: SettingsSlice }>()
  const base = saved?.previous === live ? saved.value : live
  const [edits, setEdits] = useState<Edits>({})
  const [saving, setSaving] = useState(false)
  const draft = overlay(base, edits)
  const changed = changedKeys(base, draft)
  const dirty = changed.length > 0
  const errors = draftErrors(draft, changed)

  function set(path: string, value: unknown) {
    setEdits((current) => applyEdit(base, current, path, value))
  }

  async function save(): Promise<ActionResult> {
    if (saving || !dirty || errors.length > 0) {
      return { ok: false, error: { code: 'badRequest', message: 'Nothing valid to save' } }
    }
    const latest = useStore.getState().slices.settings?.data as SettingsSlice | undefined
    const payload = tidy(overlay(latest && latest !== live ? latest : base, edits), edits)
    setSaving(true)
    try {
      const result = await act('settings.set', payload)
      if (result.ok) {
        setSaved({ previous: latest ?? live, value: payload })
        setEdits({})
        toast('Settings saved')
      }
      return result
    } finally {
      setSaving(false)
    }
  }

  return { draft, set, errors, changed, dirty, saving, save, discard: () => setEdits({}) }
}
