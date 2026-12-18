import type { AgentKind, Session } from '../contract'

/** Display names for each supported AI coding agent. */
export const AGENT_NAMES: Record<AgentKind, string> = {
  claude: 'Claude',
  codex: 'Codex',
  copilot: 'Copilot',
  antigravity: 'Antigravity',
  grok: 'Grok',
}

/** Display name for an agent kind, defaulting an omitted agent to Claude. */
export function agentName(agent?: AgentKind): string {
  return AGENT_NAMES[agent ?? 'claude']
}

/** Only Claude supports prompt, interrupt and canvas actions, including clipboard fallback. */
export function isClaudeSession(session: Session): boolean {
  return (session.agent ?? 'claude') === 'claude'
}

/** Final path segment for displaying a request's working folder. */
export function basename(path: string): string {
  return path.split('/').filter(Boolean).pop() ?? path
}
