import { create } from 'zustand'
import type { Approval } from '../../contract'
import { act, useStore } from '../../store/store'

type ModalState = { openId?: string; deciding?: string; open: (id: string) => void; close: () => void }

export const useApprovalModal = create<ModalState>()((set) => ({
  open: (openId) => set({ openId }),
  close: () => set({ openId: undefined }),
}))

const current = (id: string) =>
  (useStore.getState().slices.claude?.data as { approvals?: Approval[] } | undefined)?.approvals?.find((a) => a.id === id)

// A click is only valid while the approval is still pending in the latest slice (Review Focus 2).
export async function decide(approvalId: string, decision: 'allow' | 'deny' | 'allowSession'): Promise<{ ignored: true } | { ignored?: false; ok: boolean }> {
  if (current(approvalId)?.state !== 'pending') return { ignored: true }
  useApprovalModal.setState({ deciding: approvalId })
  const res = await act('claude.decide', { approvalId, decision })
  const { openId, close } = useApprovalModal.getState()
  useApprovalModal.setState({ deciding: undefined })
  if ((res.ok || res.error.code === 'invalidState') && openId === approvalId) close()
  return { ok: res.ok }
}
