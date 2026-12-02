import { describe, expect, it } from 'vitest'
import type { SettingsSlice } from '../../contract'
import { fx } from '../../test/harness'
import { validateSettings } from './validate'

const base = () => fx('settings').data as SettingsSlice
const withValue = (patch: Record<string, unknown>) => ({ ...base(), ...patch })
const paths = (v: unknown) => {
  const r = validateSettings(v)
  return r.ok ? [] : r.errors.map((e) => e.path)
}

describe('validateSettings', () => {
  it('okFixtureValidates', () => {
    expect(validateSettings(base())).toEqual({ ok: true })
  })

  it('approvalTimeout9Fails', () => {
    expect(paths(withValue({ approvalTimeoutSec: 9 }))).toContain('/approvalTimeoutSec')
  })

  it('approvalTimeout121Fails', () => {
    expect(paths(withValue({ approvalTimeoutSec: 121 }))).toContain('/approvalTimeoutSec')
  })

  it('approvalTimeout10And120Pass', () => {
    expect(validateSettings(withValue({ approvalTimeoutSec: 10 })).ok).toBe(true)
    expect(validateSettings(withValue({ approvalTimeoutSec: 120 })).ok).toBe(true)
  })

  it('onApprovalTimeoutOtherValueFails', () => {
    expect(paths(withValue({ onApprovalTimeout: 'allow' }))).toContain('/onApprovalTimeout')
  })

  it('latitude91Fails', () => {
    expect(paths(withValue({ city: { label: 'X', lat: 91, lon: 0 } }))).toContain('/city/lat')
  })

  it('longitude181Fails', () => {
    expect(paths(withValue({ city: { label: 'X', lat: 0, lon: 181 } }))).toContain('/city/lon')
  })

  it('ninthDockAppFails', () => {
    const dock = Array.from({ length: 9 }, (_, i) => `com.example.app${i}`)
    expect(paths(withValue({ dock }))).toContain('/dock')
    expect(validateSettings(withValue({ dock: dock.slice(0, 8) })).ok).toBe(true)
  })

  it('unknownTopLevelKeyFails', () => {
    expect(paths(withValue({ surprise: 1 }))).toContain('/surprise')
  })

  it('templateWithNewlineFails', () => {
    const promptTemplates = [{ id: 'a', label: 'A', text: 'line one\nline two' }]
    expect(paths(withValue({ promptTemplates }))).toContain('/promptTemplates/0/text')
  })
})
