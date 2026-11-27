import { render, type RenderResult } from '@testing-library/react'
import type { ReactElement } from 'react'
import { vi } from 'vitest'
import { fixtures } from '../contract'
import { useStore } from '../store/store'
import type { ActionResult, RawEnvelope, SliceName } from '../store/types'
import { useUi } from '../store/ui'

export type HarnessOptions = {
  slices?: Partial<Record<SliceName, RawEnvelope>>
  respond?: (name: string, params: unknown) => ActionResult | Promise<ActionResult>
  now?: number // unix seconds
}

// Deep-cloned contract fixture envelope: fx('system', 'ok').
export function fx(name: SliceName, variant = 'ok'): RawEnvelope {
  const byName = fixtures.slices[name] as unknown as Record<string, RawEnvelope>
  return structuredClone(byName[variant]!)
}

export function renderScreen(
  ui: ReactElement,
  opts: HarnessOptions = {},
): RenderResult & { actCalls: { name: string; params: unknown }[] } {
  const actCalls: { name: string; params: unknown }[] = []
  const respond = opts.respond ?? (() => ({ ok: true }) as ActionResult)

  useStore.setState({ ...useStore.getInitialState(), slices: { ...(opts.slices ?? {}) } })
  useUi.setState({ screen: 'home', editing: false })

  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string, init?: RequestInit) => {
      const name = url.replace('/api/actions/', '')
      const params = typeof init?.body === 'string' ? (JSON.parse(init.body) as unknown) : undefined
      actCalls.push({ name, params })
      const result = await respond(name, params)
      const status = result.ok ? 200 : result.error.code === 'denied' ? 403 : 400
      return new Response(JSON.stringify(result), {
        status,
        headers: { 'content-type': 'application/json' },
      })
    }),
  )

  if (opts.now !== undefined) {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(opts.now * 1000)
  }

  return { ...render(ui), actCalls }
}
