import { agents, type Connections } from './connections'
import { FirstRunGuide } from '../FirstRunGuide'
import { AgentConnect } from './AgentConnect'
import { useSettingsReadOnly } from './shared'

/** Settings section for connecting and disconnecting supported AI tools. */
export function ClaudeSection({ connections }: { connections: Connections }) {
  const readOnly = useSettingsReadOnly()
  return (
    <>
      {!readOnly && <FirstRunGuide />}
      {agents.map((agent) => (
        <AgentConnect key={agent} agent={agent} connections={connections} />
      ))}
    </>
  )
}
