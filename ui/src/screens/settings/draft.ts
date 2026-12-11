import { useState } from 'react'
import type { SettingsSlice } from '../../contract'
import { act, toast, useSlice, useStore } from '../../store/store'
import { validateSettings } from './validate'

export type SettingsDraft = ReturnType<typeof useSettingsDraft>
type HttpsFields = { certPath: string; keyPath: string; hostnames: string }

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

function httpsFields(lan: SettingsSlice['lan']): HttpsFields {
  return {
    certPath: lan?.tls?.certPath ?? '',
    keyPath: lan?.tls?.keyPath ?? '',
    hostnames: lan?.hostnames.join(', ') ?? '',
  }
}

function mergeHttps(lan: SettingsSlice['lan'], edits: Partial<HttpsFields>) {
  if (!lan || !Object.keys(edits).length) return lan
  const { certPath, keyPath, hostnames } = { ...httpsFields(lan), ...edits }
  const next = { ...lan, hostnames: hostnames.split(',').map((name) => name.trim()).filter(Boolean) }
  if (certPath.trim() || keyPath.trim()) next.tls = { certPath: certPath.trim(), keyPath: keyPath.trim() }
  else delete next.tls
  return next
}

export function useSettingsDraft() {
  const live = useSlice('settings').data!
  const [saved, setSaved] = useState<{ original: SettingsSlice; value: SettingsSlice }>()
  const base = saved?.original === live ? saved.value : live
  const [edits, setEdits] = useState<Partial<SettingsSlice>>({})
  const [httpsEdits, setHttpsEdits] = useState<Partial<HttpsFields>>({})
  const [saving, setSaving] = useState(false)
  const draft = { ...base, ...edits, lan: mergeHttps(base.lan, httpsEdits) }
  const https = { ...httpsFields(base.lan), ...httpsEdits }
  const httpsDirty = !equal(https, httpsFields(base.lan))
  const httpsInvalid = Boolean(https.certPath.trim()) !== Boolean(https.keyPath.trim())
  const check = validateSettings(draft)
  const errors = check.ok ? [] : check.errors
  if (httpsInvalid) errors.push({ path: '/lan/tls', message: 'Enter both paths, or leave both empty.' })
  const dirty = !equal(draft, { ...base, lan: base.lan }) || httpsDirty

  function set(path: string, value: unknown) {
    const [key, ...rest] = path.split('/').slice(1)
    const field = key as keyof SettingsSlice
    setEdits((previous) => {
      const current = field in previous ? previous[field] : base[field]
      const next = setIn(current, rest, value)
      const updated = { ...previous, [field]: next }
      if (equal(next, base[field])) delete updated[field]
      return updated
    })
  }
  const isEdited = (field: keyof SettingsSlice) => field in edits
  function setHttps(field: keyof HttpsFields, value: string) {
    setHttpsEdits((previous) => {
      const next = { ...previous, [field]: value }
      if (value === httpsFields(base.lan)[field]) delete next[field]
      return next
    })
  }
  function discard() {
    setEdits({})
    setHttpsEdits({})
  }
  async function save(httpsOnly = false) {
    if (saving || (httpsOnly ? !httpsDirty || httpsInvalid : !dirty || errors.length > 0)) return
    const original = useStore.getState().slices.settings?.data as SettingsSlice
    const latest = original === live ? base : original
    const payload = { ...latest, ...(!httpsOnly && edits), lan: mergeHttps(latest.lan, httpsEdits) }
    setSaving(true)
    try {
      const result = await act('settings.set', payload)
      if (result.ok) {
        setSaved({ original, value: payload })
        setHttpsEdits({})
        if (!httpsOnly) setEdits({})
        toast('Settings saved')
      }
    } finally {
      setSaving(false)
    }
  }
  return { draft, dirty, errors, saving, set, isEdited, save, discard, https, httpsDirty, httpsInvalid, setHttps }
}
