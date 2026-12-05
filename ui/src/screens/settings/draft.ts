import { useState } from 'react'
import type { SettingsSlice } from '../../contract'
import { act, toast, useSlice, useStore } from '../../store/store'
import type { ActionResult } from '../../store/types'
import { validateSettings, type ValidationError } from './validate'

export type SettingsDraft = {
  draft: SettingsSlice
  set: (path: string, value: unknown) => void
  errors: ValidationError[]
  dirty: boolean
  save: () => Promise<ActionResult>
}

const equal = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)

// Immutable write at a JSON-pointer path ("/city/lat", "/dock/2"); undefined removes the key.
function setIn(node: unknown, keys: string[], value: unknown): unknown {
  if (keys.length === 0) return value
  const [k, ...rest] = keys as [string, ...string[]]
  if (Array.isArray(node)) {
    const next = [...node]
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

// Display mode and LAN have their own immediate-save controls. Preserve those live values
// when the general Settings form has unsaved edits.
function preserveIPadSettings(draft: SettingsSlice, live: SettingsSlice): SettingsSlice {
  return { ...draft, ui: live.ui, lan: live.lan }
}

// Local edits over the live settings slice. Save sends the full value merged onto the slice data.
export function useSettingsDraft(): SettingsDraft {
  const slice = useSlice('settings')
  const base = slice.data as SettingsSlice
  const [local, setLocal] = useState<{ value: SettingsSlice; base: SettingsSlice }>()

  // Local edits win while they differ from the slice they started from; otherwise follow the slice.
  const pending = local && (!equal(local.value, local.base) || equal(local.value, base)) ? local.value : base
  const draft = preserveIPadSettings(pending, base)
  const dirty = !equal(draft, base)
  const check = validateSettings(draft)
  const errors = check.ok ? [] : check.errors

  const set = (path: string, value: unknown) => {
    const keys = path.split('/').slice(1)
    setLocal({ value: setIn(draft, keys, value) as SettingsSlice, base })
  }

  const save = async (): Promise<ActionResult> => {
    if (!dirty || errors.length > 0) {
      return { ok: false, error: { code: 'badRequest', message: 'Nothing valid to save' } }
    }
    const latest = useStore.getState().slices.settings?.data as SettingsSlice | undefined
    const payload = preserveIPadSettings(draft, latest ?? base)
    const res = await act('settings.set', payload)
    if (res.ok) {
      toast('Settings saved')
      setLocal({ value: payload, base: payload })
    }
    return res
  }

  return { draft, set, errors, dirty, save }
}
