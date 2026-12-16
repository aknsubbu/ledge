import type { AgentKind } from '../../../contract'
import { FirstRunGuide } from '../FirstRunGuide'
import { AgentConnect } from './AgentConnect'
import { useSettingsReadOnly } from './shared'

const AGENTS: AgentKind[] = ['claude', 'codex', 'copilot', 'antigravity', 'grok']

/** Settings section for connecting and disconnecting supported AI tools. */
export function ClaudeSection() {
  const readOnly = useSettingsReadOnly()
  return (
    <>
      {!readOnly && <FirstRunGuide />}
      {AGENTS.map((agent) => (
        <AgentConnect key={agent} agent={agent} />
      ))}
    </>
  )
}
