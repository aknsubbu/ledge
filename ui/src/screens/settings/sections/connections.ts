import { useCallback, useEffect, useState } from 'react'
import type { AgentKind, InstallPlan } from '../../../contract'
import { act } from '../../../store/store'

export const agents: AgentKind[] = ['claude', 'codex', 'copilot', 'antigravity', 'grok']
export const agentParams = (agent: AgentKind) => agent === 'claude' ? {} : { agent }
export const preview = (agent: AgentKind) => act('claude.install.preview', agentParams(agent), { silent: true })

type Status = { installed?: boolean; error?: string }
async function readStatus(agent: AgentKind): Promise<Status> {
  const result = await preview(agent)
  return result.ok ? { installed: (result.data as InstallPlan | undefined)?.alreadyInstalled } : { error: result.error.message }
}

export function useConnections(readOnly: boolean) {
  const [status, setStatus] = useState<Partial<Record<AgentKind, Status>>>({})
  useEffect(() => {
    if (readOnly) return
    let current = true
    for (const agent of agents) {
      void readStatus(agent).then((next) => {
        if (current) setStatus((all) => ({ ...all, [agent]: next }))
      })
    }
    return () => { current = false }
  }, [readOnly])
  const refresh = useCallback(async (agent: AgentKind) => {
    const next = await readStatus(agent)
    setStatus((all) => ({ ...all, [agent]: next }))
  }, [])
  return { status, refresh }
}
export type Connections = ReturnType<typeof useConnections>
