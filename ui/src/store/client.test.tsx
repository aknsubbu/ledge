import { renderHook } from '@testing-library/react'
import { expect, test } from 'vitest'
import { fixtures } from '../contract'
import { renderScreen } from '../test/harness'
import { useCanAct, useClient } from './store'

function appinfoWith(client: { kind: 'window' | 'lan'; scope?: 'control' | 'view' }) {
  const env = structuredClone(fixtures.slices.appinfo.ok)
  env.data!.client = client as typeof env.data.client
  return env
}

test('useClient reads appinfo.client', () => {
  renderScreen(<div />, { slices: { appinfo: appinfoWith({ kind: 'lan', scope: 'view' }) } })
  const { result } = renderHook(() => useClient())
  expect(result.current).toEqual({ kind: 'lan', scope: 'view' })
})

test('useCanAct is false for a view-only scope and true for control', () => {
  renderScreen(<div />, { slices: { appinfo: appinfoWith({ kind: 'lan', scope: 'view' }) } })
  expect(renderHook(() => useCanAct()).result.current).toBe(false)
})

test('useCanAct is true for a control scope', () => {
  renderScreen(<div />, { slices: { appinfo: appinfoWith({ kind: 'window', scope: 'control' }) } })
  expect(renderHook(() => useCanAct()).result.current).toBe(true)
})
