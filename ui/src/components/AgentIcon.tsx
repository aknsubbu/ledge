import antigravity from '../assets/agents/antigravity-color.svg'
import claude from '../assets/agents/claude-color.svg'
import codex from '../assets/agents/codex-color.svg'
import copilot from '../assets/agents/githubcopilot.svg'
import grok from '../assets/agents/grok.svg'
import type { AgentKind } from '../contract'

const icons: Record<AgentKind, string> = { claude, codex, copilot, antigravity, grok }

/** Decorative logo beside a visible agent name. Older sessions omit the Claude agent field. */
export function AgentIcon({ agent = 'claude', size = 18 }: { agent?: AgentKind; size?: number }) {
  return <img className="agent-icon" src={icons[agent]} alt="" width={size} height={size} />
}
