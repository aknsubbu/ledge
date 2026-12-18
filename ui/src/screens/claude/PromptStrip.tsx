import type { Session } from '../../contract'
import { isClaudeSession } from '../../lib/agents'
import { useInject } from './useInject'

// Dictate is hidden in v1 (no capability slice yet).
export const DICTATE_SUPPORTED = false

export function PromptStrip({ session, canAct }: { session?: Session; canAct: boolean }) {
  const { templates, send } = useInject()
  if (session && !isClaudeSession(session)) return null
  const disabledReason = !canAct ? 'View-only device' : !session ? 'No session' : undefined
  return (
    <div className="strip">
      <div className="g">
        {templates.map((template) => (
          <button key={template.id} type="button" className="t" disabled={Boolean(disabledReason)}
            title={disabledReason} onClick={() => session && void send(session, template)}>
            {template.label}
          </button>
        ))}
        {DICTATE_SUPPORTED && <button type="button" className="t">🎤 Dictate</button>}
        <button type="button" className="t" disabled title={canAct ? 'Not available yet' : 'View-only device'}>
          + New session
        </button>
      </div>
    </div>
  )
}
