import type { Session } from '../../contract'
import { useConfirm } from '../../components/ConfirmDialog'
import { act, toast, useSlice } from '../../store/store'

// Injection is capped at 600 bytes (S2: longer text is wrapped in paste tags).
const MAX_PROMPT_BYTES = 600

export function useInject(): { text: (label: string) => string | undefined; send: (s: Session, label: string) => Promise<void> } {
  const confirm = useConfirm()
  const templates = useSlice('settings').data?.promptTemplates ?? []
  const text = (label: string) => templates.find((t) => t.label === label)?.text

  async function send(s: Session, label: string) {
    const body = text(label)
    if (body === undefined) return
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
  return { text, send }
}
