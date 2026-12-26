import { create } from 'zustand'
import type { Approval } from '../../contract'
import { act, useStore } from '../../store/store'

// A note being typed for a deny, with the request as it was when the box was opened.
type Draft = { about: Approval; text: string }
type ModalState = { openId?: string; deciding?: string; draft?: Draft; open: (id: string) => void; close: () => void }

export const useApprovalModal = create<ModalState>()((set) => ({
  open: (openId) => set({ openId, draft: undefined }),
  close: () => set({ openId: undefined, draft: undefined }),
}))

const current = (id: string) =>
  (useStore.getState().slices.claude?.data as { approvals?: Approval[] } | undefined)?.approvals?.find((a) => a.id === id)

// A click is only valid while the approval is still pending in the latest slice (Review Focus 2).
export async function decide(
  approvalId: string,
  decision: 'allow' | 'deny' | 'allowSession',
  note?: string,
): Promise<{ ignored: true } | { ignored?: false; ok: boolean }> {
  if (current(approvalId)?.state !== 'pending') return { ignored: true }
  useApprovalModal.setState({ deciding: approvalId })
  const res = await act('claude.decide', note ? { approvalId, decision, note } : { approvalId, decision })
  const { openId, close, draft } = useApprovalModal.getState()
  useApprovalModal.setState({ deciding: undefined })
  // Too late with a note typed: the pop-up stays so the words are not lost.
  if ((res.ok || (res.error.code === 'invalidState' && !draft?.text.trim())) && openId === approvalId) close()
  return { ok: res.ok }
}
