import type { Session } from '../../contract'
import { useInject } from './useInject'

// Dictate is hidden in v1 (no capability slice yet).
export const DICTATE_SUPPORTED = false
const LABELS = ['Run tests', 'Summarize', 'Review diff', 'Commit']

export function PromptStrip({ session, canAct }: { session?: Session; canAct: boolean }) {
  const { text, send } = useInject()
  const btn = (label: string, why?: string) => (
    <button key={label} type="button" className="t" disabled={Boolean(why)} title={why} onClick={() => session && void send(session, label)}>
      {label}
    </button>
  )
  const why = (label: string) => (!canAct ? 'View-only device' : !session ? 'No session' : text(label) === undefined ? 'No template configured' : undefined)
  return (
    <div className="strip">
      <div className="g">
        {LABELS.map((l) => btn(l, why(l)))}
        {DICTATE_SUPPORTED && <button type="button" className="t">🎤 Dictate</button>}
        <button type="button" className="t" disabled title={canAct ? 'Not available yet' : 'View-only device'}>
          + New session
        </button>
      </div>
    </div>
  )
}
