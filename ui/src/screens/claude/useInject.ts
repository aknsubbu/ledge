import type { PromptTemplate, Session } from '../../contract'
import { useConfirm } from '../../components/ConfirmDialog'
import { isClaudeSession } from '../../lib/agents'
import { act, toast, useSlice } from '../../store/store'

// Injection is capped at 600 bytes (S2: longer text is wrapped in paste tags).
const MAX_PROMPT_BYTES = 600

export function useInject() {
  const confirm = useConfirm()
  const templates = useSlice('settings').data?.promptTemplates ?? []

  async function send(s: Session, template: PromptTemplate) {
    if (!isClaudeSession(s)) return
    const body = template.text
    if (new TextEncoder().encode(body).length > MAX_PROMPT_BYTES) {
      toast('Prompt too long (max 600 bytes)')
      return
    }
    const busy = s.status === 'working' || s.status === 'needsYou'
    if (busy) {
      const ok = await confirm({
        title: `${s.project} is busy`,
        body:
          s.status === 'needsYou'
            ? 'This session is waiting for approval. Sending now may answer its prompt.'
            : 'This session is working. Sending now may disturb its current turn.',
        confirmLabel: 'Send anyway',
      })
      if (!ok) return
    }
    const res = await act('claude.inject', { sessionId: s.id, text: body, ...(busy ? { force: true } : {}) })
    if (res.ok && (res.data as { via?: string } | undefined)?.via === 'clipboard') toast('Copied — paste into your terminal')
  }
  return { templates, send }
}
